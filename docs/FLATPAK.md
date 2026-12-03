# Flatpak and non-nixpkgs packages

Use this list to reinstall apps **not managed by NixOS/Home Manager**. Flatpak
is mutable state: `nixos-rebuild switch` installs the Flatpak runtime but does
not reinstall these apps.

The declarative source of truth is the typed inventory in
`profiles/workstation.nix`, validated by
`modules/applications/flatpak.nix`. That module is imported only by the
workstation profile, so recovery and minimal systems do not inherit the
desktop app set. The generated manifest is available at
`/etc/insta-nix/flatpak/manifest.json`. Evaluation and build never install a
Flatpak; reconciliation is a separate task.

## Reconciliation

`flatpak-reconcile` installs only the refs marked `enable = true` in the
manifest, one scope at a time. It never uninstalls, never touches app data
(`~/.var/app`), never runs `--unused`, and never updates an already-installed
ref.

```bash
# Report only; never adds remotes or installs anything.
flatpak-reconcile --plan --user
sudo flatpak-reconcile --plan --system

# Apply missing approved refs for one scope.
flatpak-reconcile --apply --user
sudo flatpak-reconcile --apply --system

# Read the last persisted result.
flatpak-reconcile --status --user
sudo flatpak-reconcile --status --system
```

Rules enforced by the reconciler:

- `--user` or `--system` is required and never inferred. Running `--user` as
  root is refused; user apps are managed by the owning user.
- `--plan` lists missing remotes/refs and mismatches without mutating state.
- A remote that exists with an unexpected URL stops the run before any change.
- Only refs absent from the installation are installed. Existing unrelated
  apps and their data are left alone.
- Network operations use a bounded retry with exponential backoff (3 attempts,
  5s initial delay, capped at 60s by default) and a per-scope lock prevents
  concurrent runs.

Reconciliation runs outside activation:

- System scope: `flatpak-reconcile-system.timer` runs
  `flatpak-reconcile --system --apply` 3 minutes after boot and every 12 hours.
- User scope: the Home Manager timer `flatpak-reconcile.timer` runs
  `flatpak-reconcile --user --apply` 2 minutes after the user manager starts
  and every 12 hours. It has an explicit `HOME` and `XDG_STATE_HOME` and never
  uses `sudo`.

Both are oneshot units with no `Restart=`, so an offline machine or failed
network request is recorded in the status file but cannot fail a
`nixos-rebuild switch`, boot, or graphical login.

Status is per scope:

- System: `/var/lib/insta-nix/flatpak/status.json`
- User: `$XDG_STATE_HOME/insta-nix/flatpak/status.json`

The JSON includes `result` (`ok`, `planned`, `blocked`, `mismatch`, `failed`,
or `never-run`), `exit_code`, missing refs/remotes, mismatches, installed refs,
and errors. Lock and status files are mode `0700`.

- Flatpak is enabled system-wide in `modules/desktop/default.nix`.
- User apps are installed in **user scope**; Signal uses **system scope**.
  Scope is recorded per entry and is never inferred or changed automatically.
- Versions recorded on **2026-11-11** unless noted; the `stable` branch updates
  itself. Versions in the inventory are documentation only, not install pins.
- Optional KiCad libraries are present but disabled until availability and a
  compatible branch are verified.

## Apps

| App | Flatpak ID | Scope | Version | Notes |
|---|---|---|---|---|
| Brave | `com.brave.Browser` | user | 1.99.55 | Default for HTTP/HTTPS |
| Discord | `com.discordapp.Discord` | user | 1.0.168 | |
| VS Code | `com.visualstudio.code` | user | 1.139.1 | |
| Obsidian | `md.obsidian.Obsidian` | user | 1.15.0 | |
| LosslessCut | `no.mifi.losslesscut` | user | 3.69.0 | |
| Zotero | `org.zotero.Zotero` | user | 10.0.8 | Checked 2026-11-30 |
| Blender | `org.blender.Blender` | user | 5.2 | LTS 5.2.0 |
| FreeCAD | `org.freecad.FreeCAD` | user | 1.1.4 | |
| KiCad | `org.kicad.KiCad` | user | 10.0.8 | Includes libraries |
| LibrePCB | `org.librepcb.LibrePCB` | user | 2.1.1 | |
| OpenSCAD | `org.openscad.OpenSCAD` | user | 2021.01 | Current upstream stable |
| Signal | `org.signal.Signal` | system | 8.34.0 | Separate install |

## Reinstall

The reconciler above performs steps 1-3 from the manifest. The manual commands
below remain available for recovery or for adding an app that is not yet in the
inventory.

### 1. Add Flathub

```bash
flatpak remote-add --if-not-exists --user \
  flathub https://dl.flathub.org/repo/flathub.flatpakrepo

sudo flatpak remote-add --if-not-exists --system \
  flathub https://dl.flathub.org/repo/flathub.flatpakrepo
```

### 2. User apps

```bash
flatpak install --user -y flathub \
  com.brave.Browser \
  com.discordapp.Discord \
  com.visualstudio.code \
  md.obsidian.Obsidian \
  no.mifi.losslesscut \
  org.zotero.Zotero \
  org.blender.Blender \
  org.freecad.FreeCAD \
  org.kicad.KiCad \
  org.librepcb.LibrePCB \
  org.openscad.OpenSCAD
```

### 3. Signal

```bash
sudo flatpak install --system -y flathub org.signal.Signal
```

### 4. KiCad libraries

KiCad normally installs them. If missing:

```bash
flatpak install --user -y flathub \
  org.kicad.KiCad.Library.Footprints/x86_64/stable \
  org.kicad.KiCad.Library.Packages3D/x86_64/stable \
  org.kicad.KiCad.Library.Symbols/x86_64/stable \
  org.kicad.KiCad.Library.Templates/x86_64/stable
```

Check:

```bash
flatpak list --user --runtime --columns=application,branch \
  | grep org.kicad.KiCad.Library
```

## Update and clean up

```bash
flatpak update --user
sudo flatpak update --system

flatpak list --user --app --columns=application,name,version,branch,origin
flatpak list --system --app --columns=application,name,version,branch,origin

flatpak uninstall --unused --user
sudo flatpak uninstall --unused --system
```

Always pass `--user` or `--system`: both installations have a remote named
`flathub`, so Flatpak would otherwise ask which one to use.

## Data

- User apps: `~/.var/app/<flatpak-id>`
- User Flatpak: `~/.local/share/flatpak`
- System Flatpak: `/var/lib/flatpak`

`flatpak uninstall` keeps data in `~/.var/app`; use `--delete-data` only when
you really want to remove it. Back up `~/.var/app` when moving machines.

## Non-nixpkgs packages managed by Nix

These build from source/AppImage in the repo; `nixos-rebuild switch` installs
them automatically:

| Package | Source | Definition |
|---|---|---|
| `misterdownloadmanager` | Upstream AppImage | `pkgs/misterdownloadmanager` |
| `lightworks-with-desktop` | Lightworks + desktop file/icon | `pkgs/lightworks` |
| `blueman` | nixpkgs, duplicate autostart removed | `pkgs/blueman` |
| `fcitx5` | nixpkgs, duplicate autostart removed | `pkgs/fcitx5` |

Tools in `~/.local/bin` created by uv/pip/npm or personal scripts are external
user tooling and outside this file.

## Restore after reinstall

1. Install NixOS and run
   `sudo nixos-rebuild switch --flake git+file:///etc/nixos#laptop`.
2. Add the Flathub remotes.
3. Install the user apps and Signal.
4. Restore `~/.var/app` if you need app data.
5. Run `flatpak update --user` and `sudo flatpak update --system`.
