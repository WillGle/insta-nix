# Flatpak and non-nixpkgs apps

This page lists apps that are **not managed by NixOS or Home Manager**. You
need it when you reinstall the machine.

Flatpak apps are not part of the NixOS build. `nixos-rebuild switch` installs
the Flatpak runtime, but it does not reinstall these apps.

The app list is in `modules/features/flatpak/apps.nix`.
`modules/applications/flatpak.nix` checks it. The full `personal` profile uses this
list for both `laptop` and `personal`. `minimal` and recovery do not get these apps.

The manifest is at `/etc/insta-nix/flatpak/manifest.json`. Builds never install
an app. You install them in a separate sync step.

## Sync apps

`flatpak-reconcile` installs only entries with `enable = true` in the manifest.
It handles one scope at a time.

It never:

- uninstalls an app
- touches app data in `~/.var/app`
- runs `--unused`
- updates an app that is already installed

```bash
# Show the plan. This does not add remotes or install anything.
flatpak-reconcile --plan --user
sudo flatpak-reconcile --plan --system

# Install missing approved refs for one scope.
flatpak-reconcile --apply --user
sudo flatpak-reconcile --apply --system

# Read the last saved result.
flatpak-reconcile --status --user
sudo flatpak-reconcile --status --system
```

Rules:

- You must pass `--user` or `--system`. The tool never guesses.
- `--user` as root is refused. The owning user manages user apps.
- `--plan` lists missing remotes and refs, plus mismatches, without changing
  anything.
- A remote with an unexpected URL stops the run before any change.
- Only missing refs are installed. Existing unrelated apps and their data are
  left alone.
- Network operations retry 3 times. The first delay is 5 seconds, and the cap
  is 60 seconds by default.
- A per-scope lock stops two runs from overlapping.

## Automatic runs

Reconciliation runs outside activation:

- **System scope:** `flatpak-reconcile-system.timer` runs
  `flatpak-reconcile --system --apply` 3 minutes after boot and every 12 hours.
- **User scope:** the Home Manager timer `flatpak-reconcile.timer` runs
  `flatpak-reconcile --user --apply` 2 minutes after the user manager starts
  and every 12 hours. It is added only when the inventory has an enabled
  user-scope ref. It sets `HOME` and `XDG_STATE_HOME` explicitly and never
  uses `sudo`.

Both are oneshot units with no `Restart=`. If the machine is offline or a
network request fails, the result is saved in the status file. It cannot fail
`nixos-rebuild switch`, boot, or graphical login.

## Status files

Status is stored per scope:

- System: `/var/lib/insta-nix/flatpak/status.json`
- User: `$XDG_STATE_HOME/insta-nix/flatpak/status.json`

The JSON contains:

- `result`: `ok`, `planned`, `blocked`, `mismatch`, `failed`, or `never-run`
- `exit_code`
- missing refs and remotes
- mismatches
- installed refs
- errors

Lock and status files use mode `0700`.

## Scope and versions

- Flatpak is enabled system-wide by the desktop feature
  (`modules/personal/linux.nix`).
- User apps use **user scope**. Signal uses **system scope**.
- Scope is recorded for each entry. It is never inferred or changed
  automatically.
- Versions were recorded on **2026-11-11** unless noted. The `stable` branch
  updates itself. Versions in the inventory are documentation only, not install
  pins.
- The optional KiCad libraries are present but disabled until someone verifies
  availability and a compatible branch.

## Apps

| App | Flatpak ID | Scope | Version | Notes |
|---|---|---|---|---|
| Brave | `com.brave.Browser` | user | 1.99.55 | Default for HTTP and HTTPS |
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

## Manual reinstall

The reconciler runs steps 1–3 from the manifest. You can still use the manual
commands below for recovery or for an app that is not in the inventory yet.

### 1. Add Flathub

```bash
flatpak remote-add --if-not-exists --user \
  flathub https://dl.flathub.org/repo/flathub.flatpakrepo

sudo flatpak remote-add --if-not-exists --system \
  flathub https://dl.flathub.org/repo/flathub.flatpakrepo
```

### 2. Install user apps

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

### 3. Install Signal

```bash
sudo flatpak install --system -y flathub org.signal.Signal
```

### 4. Install KiCad libraries

KiCad normally installs them. If they are missing:

```bash
flatpak install --user -y flathub \
  org.kicad.KiCad.Library.Footprints/x86_64/stable \
  org.kicad.KiCad.Library.Packages3D/x86_64/stable \
  org.kicad.KiCad.Library.Symbols/x86_64/stable \
  org.kicad.KiCad.Library.Templates/x86_64/stable
```

Check them:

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

Always pass `--user` or `--system`. Both installations have a remote named
`flathub`, so Flatpak would otherwise ask which one to use.

## Data

| Data | Location |
|---|---|
| User app data | `~/.var/app/<flatpak-id>` |
| User Flatpak install | `~/.local/share/flatpak` |
| System Flatpak install | `/var/lib/flatpak` |

`flatpak uninstall` keeps data in `~/.var/app`. Use `--delete-data` only when
you really want to remove it. Back up `~/.var/app` when you move to a new
machine.

## Apps managed by Nix

These build from source or an AppImage in this repo. `nixos-rebuild switch`
installs them automatically:

| Package | Source | Definition |
|---|---|---|
| `misterdownloadmanager` | Upstream AppImage | `pkgs/misterdownloadmanager` |
| `lightworks-with-desktop` | Lightworks plus desktop file and icon | `pkgs/lightworks` |
| `blueman` | nixpkgs, duplicate autostart removed | `pkgs/blueman` |
| `fcitx5` | nixpkgs, duplicate autostart removed | `pkgs/fcitx5` |

Tools in `~/.local/bin` created by uv, pip, npm, or personal scripts are
external user tools. This page does not cover them.

## Restore after reinstall

1. Install NixOS and run
   `sudo nixos-rebuild switch --flake git+file:///etc/nixos#laptop`.
2. Add the Flathub remotes.
3. Install the user apps and Signal.
4. Restore `~/.var/app` if you need app data.
5. Run `flatpak update --user` and `sudo flatpak update --system`.
