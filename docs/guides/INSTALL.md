# Install NixOS from the Minimal ISO

There are two install paths:

1. Standard bootstrap: install `minimal`, `workspace`, or `personal` from the NixOS live ISO.
2. Verified release installer: install a checked release from another machine.
   This is the production path.

## Standard bootstrap

From the NixOS live ISO:

> **Warning: this wipes the disk.**
>
> - All partitions and data on the disk are deleted.
> - It creates a 512 MiB FAT32 ESP (label `ESP`) and an ext4 root (label
>   `nixos`) with the rest of the disk.
> - It formats both. No swap. No undo.
> - It asks you to type `ERASE <disk-serial>`. After that, it partitions,
>   formats, and installs without asking again.

```bash
curl -fsSL https://raw.githubusercontent.com/WillGle/insta-nix/main/scripts/install-minimal.sh \
  | sudo bash -s -- /dev/nvme0n1
```

From a checkout, choose the target host explicitly:

```bash
sudo ./scripts/install-minimal.sh --host workspace /dev/disk/by-id/<target-disk>
```

| Host | First boot |
|---|---|
| `minimal` (default) | Console and SSH |
| `workspace` | Sway, Foot, Neovim, tmux, Zsh, and fzf |
| `personal` | Shared workspace plus Will's apps and services |

The installer generates the hardware configuration, copies the repo to
`/etc/nixos`, and prompts for the password for `will`. SSH uses port 2222 and
accepts keys from `hosts/laptop/ssh-keys.nix`.

One-line install with a key:

```bash
curl -fsSL https://raw.githubusercontent.com/WillGle/insta-nix/main/scripts/install-minimal.sh \
  | sudo INSTA_NIX_SSH_KEY="$(cat ~/.ssh/id_ed25519.pub)" bash -s -- /dev/nvme0n1
```

After first boot, choose one:

1. Keep `minimal` and set it up yourself.
2. Switch to the full `personal` profile:

   ```bash
   sudo nixos-rebuild switch --flake path:/etc/nixos#personal
   ```

   `personal` reuses the hardware config from `minimal`. It does not repartition
   the disk. For custom hardware or policy, copy a host from `hosts/laptop`.

The rest of this guide is the verified release path. It is still the production
installer.

Replace every `<...>` value. Run the blocks in order. Stop on any error.

The installer handles partitioning itself; it does not use disko. It checks
the release manifest and disk identity right before it changes the disk.

On the custom recovery ISO, an authorized console can run
`insta-nix-bootstrap`. The menu lets you enter the release digest once, verify
the release, pick the whole disk that matches the inventory and serial, run
preflight, then prepare or install. Preparation still needs the `ERASE
<serial>` confirmation and all inventory and Vault checks. Installation needs
the expected filesystems mounted as described below. The menu never formats,
mounts, or installs a disk by itself. `100% free` alone is not enough. The
terminal and unselected-disk tests pass, but the full ISO install is not
validated yet.

## Before you start

You need:

- An x86_64 UEFI NixOS Minimal ISO.
- A recovery console that is separate from the target OS.
- Ethernet on the laptop before booting the ISO.
- A backup of Vault and any other data you need, on separate media.
- A trusted channel for the release SHA-256.

Check that you can read the backup before you change any partitions.

Collect these values:

| Value | Meaning |
|---|---|
| `<release-directory>` | Folder holding the prepared release. It must be new and outside the checkout. |
| `<installer-checkout>` | Git checkout at the release revision |
| `<sha256-of-SHA256SUMS>` | Hash printed by the builder |
| `<disk-by-id>` | Whole-disk path under `/dev/disk/by-id/` |
| `<disk-serial>` | Serial number of that disk |
| `<root-ext4-uuid>` | Root filesystem UUID |
| `<esp-fat-volume-uuid>` | ESP filesystem UUID |
| `<vault-ext4-uuid>` | Vault filesystem UUID |

Keep private keys and passwords out of the repository.

## Quick runbook

### 1. Build the release (on the builder)

Use a clean checkout on a machine with a persistent Nix store.

```bash
cd '<installer-checkout>'
revision=$(git rev-parse HEAD)
release='<release-directory>'
bash install/prepare-release.sh "$revision" laptop-base "$release"
sha256sum "$release/SHA256SUMS" | awk '{print $1}'
```

The output folder must be new and outside the checkout. Save the printed
SHA-256 for the Live session.

### 2. Set and check the Live values

Boot the UEFI NixOS Minimal ISO. Put the release on persistent storage that is
not the target disk and not `/mnt`.

```bash
release='<release-directory>'
installer='<installer-checkout>'
manifest_sha256='<sha256-of-SHA256SUMS>'
disk_by_id='/dev/disk/by-id/<whole-disk>'
serial='<disk-serial>'
root_uuid='<root-ext4-uuid>'
esp_uuid='<esp-fat-volume-uuid>'
vault_uuid='<vault-ext4-uuid>'

[[ "$(git -C "$installer" rev-parse HEAD)" == "$(sed -n '1p' "$release/release")" &&
   "/dev/disk/by-uuid/$root_uuid" == "$(sed -n '4p' "$release/release")" &&
   "/dev/disk/by-uuid/$esp_uuid" == "$(sed -n '5p' "$release/release")" &&
   "/dev/disk/by-uuid/$vault_uuid" == "$(sed -n '6p' "$release/release")" ]] ||
  { printf 'error: installer or filesystem IDs differ from release\n' >&2; exit 1; }
```

The installer checkout must be the release revision. The UUIDs must match
lines 4–6 of the `release` file. Use an absolute release path.

### 3. Verify and preflight

```bash
bash "$installer/install.sh" "$release" "$manifest_sha256" --check-bundle
sudo bash "$installer/install.sh" "$release" "$manifest_sha256" \
  --preflight "$disk_by_id" "$serial"
```

`--check-bundle` checks the release files. `--preflight` is read-only. It must
pass immediately before partitioning.

### 4. Prepare, mount, and install

> **Warning:** `--prepare-disk` erases the selected disk. Check `disk_by_id` and
> `serial` twice.

```bash
sudo bash "$installer/install.sh" "$release" "$manifest_sha256" \
  --prepare-disk "$disk_by_id" "$serial"

sudo mkdir -p /mnt /mnt/boot /mnt/vault
sudo mount "/dev/disk/by-uuid/$root_uuid" /mnt
sudo mount "/dev/disk/by-uuid/$esp_uuid" /mnt/boot
sudo mount "/dev/disk/by-uuid/$vault_uuid" /mnt/vault

sudo bash "$installer/install.sh" "$release" "$manifest_sha256" \
  --install-mounted "$disk_by_id" "$serial"
```

Type `ERASE <disk-serial>` when prompted.

This formats the OS disk only. Vault is not formatted. If root and ESP already
exist, skip `--prepare-disk` and start with `mkdir`.

### 5. Save metadata, reboot, and verify

```bash
release_metadata_dir=/etc/nixos-release
sudo install -d -m 0755 "/mnt$release_metadata_dir"
sudo install -m 0644 "$release/release" "$release/SHA256SUMS" \
  "/mnt$release_metadata_dir/"

sudo reboot
```

Remove the Live media and boot the installed disk. Confirm the new SSH host
fingerprint on the console, then reconnect:

```bash
ssh -p 2222 '<admin-user>@<laptop-address>'
sudo bash /etc/nixos/install.sh /etc/nixos-release \
  '<sha256-of-SHA256SUMS>' --verify
```

`--verify` checks the booted closure, the `/`, `/boot`, and `/mnt/vault`
mounts, and SSH.

Check Vault data. Confirm that an older boot generation is still selectable
before you deploy the full profile.

## Recovery image (under development)

You can build the locked recovery image without activating the host:

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#nixosConfigurations.recovery-iso.config.system.build.isoImage
```

The recovery profile reads controller public keys from
`hosts/laptop/ssh-keys.nix`. Remote login stays unavailable until an
owner-approved key is enrolled.

SSH accepts keys only for `recovery`. Root and password login are disabled.
Verify the new SSH host fingerprint at the recovery console, or through a
previously trusted channel, before connecting.

The `recovery` account has no blanket `sudo` access. Privileged installation
needs a separately authorized console procedure. The image does not install or
format disks on boot. Its installer files are under `/iso`. `recovery-doctor`
and `recovery-preflight` run their read-only checks.

After building, compute the image SHA-256 and deliver it through an
authenticated channel that is independent of the image download. A hash printed
locally does not establish trust. The publication location, signing key, and
trust anchor are still owner decisions.

The ISO and its VM acceptance test are still under development. A build does
not prove that the image boots on real hardware.

The disposable test `tests/recovery-iso-test.sh`:

- creates temporary SSH keys and virtual disks
- builds a fixture image from a copy of tracked source
- boots it with and without networking

It needs KVM or QEMU emulation, a lot of temporary storage, and loopback port
2242. Override the port with `D03_TEST_SSH_PORT`. It does not enroll a
production key or publish an ISO.

## Prepare an install release

The `laptop-base` and `laptop` profiles share storage, hardware facts, boot
config, networking, and SSH login.

1. Put the controller's **public** SSH key in `hosts/laptop/ssh-keys.nix`.
2. Check the filesystem IDs in `hosts/laptop/storage.nix` against the machine
   inventory.
3. Commit the changes.

The operator needs:

- the whole-disk by-id name and serial for the OS SSD
- the filesystem UUID for Vault

Build from a clean checkout on a machine with a persistent Nix store:

```bash
revision=$(git rev-parse HEAD)
bash install/prepare-release.sh "$revision" laptop-base "$PWD/../laptop-base-release"
```

The builder evaluates the locked flake, checks the SSH key, and builds the full
closure.

The output contains:

- `closure.nar`
- a Git bundle
- mount bindings
- `SHA256SUMS`

Save the printed SHA-256 for `SHA256SUMS` through a trusted channel. Keep the
release and ISO checksum with the machine inventory.

Prepare the full `laptop` release the same way if you need offline deployment.

## Boot the Live ISO and check the target

Use the recovery console to boot the ISO. Start temporary SSH with the
controller's public key in the Live user's authorized keys. Confirm the SSH
host fingerprint through the console.

Transfer the release and a checkout of the same installer revision over SSH, or
use separate media. Put the large release on persistent staging storage. It
must be outside the target disk and outside `/mnt`. Check free space first.

```bash
bash install.sh "$release" "$manifest_sha256" --check-bundle
sudo bash install.sh "$release" "$manifest_sha256" --preflight "$disk_by_id" "$serial"
```

Run preflight immediately before partition changes. The installer reads the
protected Vault UUID from the release. Stop on any mismatch.

The script checks:

- the selected disk and its descendants
- mounts
- swap
- device holders

If root and ESP already exist, mount root at `/mnt`, its ESP at `/mnt/boot`,
and the existing Vault at `/mnt/vault`. Then install.

For a clean install, create the GPT, ext4 root, and FAT ESP with:

```bash
sudo bash install.sh "$release" "$manifest_sha256" --prepare-disk "$disk_by_id" "$serial"
```

It asks you to type `ERASE` followed by the verified serial.

### Manual partitioning

If you partition by hand:

- Give the new ext4 filesystem the provisioned UUID with `mkfs.ext4 -U`.
- Give the FAT ESP its provisioned volume ID with `mkfs.fat -i`. Use the
  UUID's eight hex digits without the hyphen.

On a replacement host, assign new unique IDs and prepare a release with those
IDs before formatting.

Keep the Vault disk out of the formatting step. Mount the existing Vault
filesystem at `/mnt/vault` only for `--install-mounted`.

## Install and reconnect

Mount the verified root at `/mnt`, its ESP at `/mnt/boot`, and the existing
Vault at `/mnt/vault`. Do not mount anything else under `/mnt`.

```bash
sudo bash install.sh "$release" "$manifest_sha256" \
  --install-mounted "$disk_by_id" "$serial"
```

The installer:

1. Verifies the release and mounted filesystem identities.
2. Imports the closure directly into the target store.
3. Keeps the release source as a Git checkout under `/etc/nixos`.
4. Uses the Live ISO's native `nixos-install`.

The ISO's writable overlay does not hold the system closure. Set a local
password for the admin user with `nixos-enter` if you need console login or
password-based `sudo`.

Reboot from the recovery console. Validate the new host fingerprint before you
accept it on the controller.

After logging in over SSH on port 2222, verify the booted system with the same
manifest. In this mode, only `release` and `SHA256SUMS` are needed:

```bash
bash /etc/nixos/install.sh "$release_metadata_dir" "$manifest_sha256" --verify
```

Check Vault data. Confirm that an earlier boot generation can be selected from
the console. Then deploy the full laptop profile as a normal NixOS
generation update.

The base installation remains in the boot menu after the update. Do not format
again during the update.

## Development runtime

The full laptop profile includes C/C++, Python, Node.js, and Rust tools.

- Use `nix develop` for project-specific libraries and compiler versions.
- To scope the native library search path to one foreign tool and its children,
  run `with-nix-runtime codex-lb`.

## Release checks

```bash
./scripts/validate.sh
./scripts/validate-release.sh
```

`validate-release.sh` is the single release gate. It:

- runs the static checks
- builds both laptop closures
- runs both VM tests when `/dev/kvm` is available
- runs `scripts/release-smoke.sh` with the laptop closure's tools on `PATH`

The smoke suite tests:

- native-runtime loading
- pip
- Node
- Rust
- C++ compile, link, and run
- Restic init, backup, integrity check, staged restore, and byte comparison

Every required check must pass. A missing KVM device or unavailable tool is
reported as blocked and fails the gate. It is not skipped silently.

The gate writes `release-validation.json` with one status per check. The
optional hardware-only acceptance check stays `not-run` until the owner agrees
to test the real machine. CI runs the same entrypoint and uploads that file.

The storage test boots UEFI guests with both attachment orders. It exercises
serial, mount, swap, and protected-filesystem checks. It reads the Vault
sentinel again after reboot.

The installation fixture tests formatting, offline closure import, UEFI boot,
and SSH authentication on disposable disks.

Boot the release ISO itself and confirm remote access on your hardware before
publishing a release.

## Recover an existing installation

From Minimal Live, mount the verified root and ESP as above.

If the target store still contains the release, run this as root:

```bash
install.sh "$release" "$manifest_sha256" --repair-boot "$disk_by_id" "$serial"
```

It verifies the same disk and re-registers the release and bootloader. Keep
`release` and `SHA256SUMS` available even when the closure is kept only on
disk.

If the store is missing or damaged, use the full release with
`--install-mounted`.

For a generation regression:

1. Select the last good generation in systemd-boot.
2. Use `nixos-rebuild switch --rollback` when appropriate.

Capture hardware facts with:

```bash
nixos-generate-config --no-filesystems --show-hardware-config
```

Review the generated module against `hosts/laptop/hardware.nix`. Keep storage
policy in `storage.nix`.

## Back up and restore state

Use a Restic repository on another machine or separate backup media. Create it
with `restic init` after exporting `RESTIC_REPOSITORY` and
`RESTIC_PASSWORD_FILE`.

Store the password and credentials separately from the laptop and the backup
media. Before replacement, stop stateful apps or export their databases so the
files are consistent.

```bash
bash install/data.sh backup "$HOME/Documents" "$HOME/.ssh" /mnt/vault/data
bash install/data.sh check
bash install/data.sh restore "$snapshot_id" /path/to/new-restore-staging
```

Choose app state and secret paths explicitly. Include service state or SSH host
keys with a privileged backup when needed. Review the staged restore before you
move data back or reuse old SSH host keys.

Backups keep public and private SSH material only for the paths you pass to the
script.

Vault ownership setup runs after the expected filesystems are mounted. It
creates `data` and `lmstudio-models` for the primary user.

For NVMe temperature, percentage used, media errors, and lifetime writes:

```bash
sudo smartctl -a /dev/disk/by-id/<disk>
sudo nvme smart-log <device>
```

The `smartd` journal records disk-health warnings.
