# Remote installation from NixOS Minimal Live

## Custom recovery image (under development)

The locked custom recovery image can be built without activating the host:

```bash
nix build --no-link --no-update-lock-file --no-write-lock-file \
  .#nixosConfigurations.recovery-iso.config.system.build.isoImage
```

The recovery profile reads controller public keys from
`hosts/laptop/ssh-keys.nix`. Until an owner-approved key is enrolled, remote
login is unavailable. SSH accepts keys only for `recovery`; root and password
login are disabled. Verify the newly generated SSH host fingerprint at the
recovery console or through a previously trusted channel before connecting.
The account has no blanket sudo access: privileged installation requires a
separately authorized console procedure. The image does not install or format
disks on boot. Its installer files are under `/iso`; `recovery-doctor` and
`recovery-preflight` invoke their respective read-only checks.

After building, compute the image SHA-256 and deliver it through an
authenticated channel independent of the image download. A locally printed
hash alone does not establish trust. Publication location, signing key, and
trust anchor are still owner decisions. The ISO and its VM acceptance test
remain under development; no physical boot is asserted by a build.

The disposable test `tests/recovery-iso-test.sh` creates temporary SSH keys
and virtual disks, builds a fixture image from a copy of tracked source, and
boots it with and without networking. It requires KVM or QEMU emulation,
substantial temporary storage, and loopback port 2242 (override with
`D03_TEST_SSH_PORT`). It does not enroll a production key or publish an ISO.

Use an x86_64 UEFI NixOS Minimal ISO and a recovery console independent of
the target OS. Connect the laptop to Ethernet before booting the ISO. Keep a
backup of Vault and any system data you need on separate media. Confirm you
can read the backup before changing partitions.

## Prepare an install release on the builder

The `laptop-base` and `laptop` profiles share storage, hardware facts, boot
configuration, networking and the SSH login. Put the controller's **public**
SSH key in `hosts/laptop/ssh-keys.nix`. Check the filesystem IDs in
`hosts/laptop/storage.nix` against the machine inventory and commit changes.
The operator needs the whole-disk by-id name and serial for the OS SSD and the
filesystem UUID for Vault. Keep private keys and passwords outside the repo.

From a clean checkout on a machine with a persistent Nix store:

```bash
revision=$(git rev-parse HEAD)
bash install/prepare-release.sh "$revision" laptop-base "$PWD/../laptop-base-release"
```

The builder evaluates the locked flake, checks the SSH key and builds the full
closure. The output contains `closure.nar`, a Git bundle, mount bindings and
`SHA256SUMS`. Save the SHA-256 printed for `SHA256SUMS` through a trusted channel.
Keep the resulting release and the ISO checksum with the machine inventory.
Prepare the full `laptop` release the same way if you need offline deployment.

## Boot Minimal Live and verify the target

Use the recovery console to boot the ISO and start temporary SSH with the
controller's public key in the Live user's authorized keys. Confirm the SSH
host fingerprint via the console. Transfer the release and a checkout of the
same installer revision over SSH or use separate media. Put the large release
on persistent staging storage available in the Live environment, outside the
target disk and outside `/mnt`. Check available space before transferring it.

```bash
bash install.sh "$release" "$manifest_sha256" --check-bundle
sudo bash install.sh "$release" "$manifest_sha256" --preflight "$disk_by_id" "$serial"
```

Run the preflight immediately before partition changes. The installer reads
the protected Vault UUID from the release. Stop on any mismatch. The script
checks the selected disk and its descendants, including mounts, swap and
device holders.

If root and ESP are already prepared, mount only the intended root at `/mnt`
and its ESP at `/mnt/boot`. For a clean install, create the GPT, ext4 root and
FAT ESP using the following command. It asks you to type `ERASE` followed by
the verified serial.

```bash
sudo bash install.sh "$release" "$manifest_sha256" --prepare-disk "$disk_by_id" "$serial"
```

For manual partitioning, give the new ext4 filesystem
the provisioned UUID with `mkfs.ext4 -U`, and give the FAT ESP its provisioned
volume ID with `mkfs.fat -i` (the UUID's eight hex digits without the hyphen).
On a replacement host, assign new unique IDs and prepare a release containing
those IDs before formatting. Keep the Vault disk out of this operation and
leave it unmounted in the Live environment.

## Install and reconnect

```bash
sudo bash install.sh "$release" "$manifest_sha256" \
  --install-mounted "$disk_by_id" "$serial"
```

The installer verifies the release and the mounted filesystem identities, then
imports the closure directly into the target store. It preserves the release
source as a Git checkout under `/etc/nixos` and uses the Live ISO's native
`nixos-install`. The ISO's writable overlay does not hold the system closure.
Set a local password for the administrative user via `nixos-enter` if needed
for console login or password-based sudo. Reboot from the recovery console.
Validate the new host fingerprint before accepting it on the controller.

After logging in over SSH on port 2222, run verification with the same release
manifest. In this mode only `release` and `SHA256SUMS` are needed:

```bash
bash /etc/nixos/install.sh "$release_metadata_dir" "$manifest_sha256" --verify
```

Check your Vault data and confirm an earlier boot generation can be selected
from the console before deploying the full workstation profile. Deploy the
full profile as a regular NixOS generation update. The base installation is
in the boot menu after that update. Avoid formatting again during the update.

## Development runtime

The workstation profile includes C/C++, Python, Node.js and Rust tools. Use
`nix develop` for project-specific libraries and compiler versions. To scope
the native library search path to a foreign tool and its children, run
`with-nix-runtime codex-lb`.

## Regression checks

```bash
./scripts/validate.sh
./scripts/validate-release.sh
```

`validate-release.sh` is the single release gate. It runs the static checks,
builds both laptop closures, executes both VM tests when `/dev/kvm` is
available, and runs `scripts/release-smoke.sh` with the laptop closure's tools
on `PATH`. The smoke suite exercises native-runtime loading, pip, Node, Rust,
C++ compilation/linking and execution, plus Restic init, backup, integrity
check, staged restore and byte comparison. Every required check must pass; a
missing KVM device or an unavailable tool is reported as blocked and fails the
gate instead of being skipped silently.

The gate writes `release-validation.json` with per-check statuses. The optional
hardware-only acceptance check remains `not-run` until the owner consents to
testing the real machine. CI runs the same entrypoint and uploads that artifact.

The storage test boots UEFI guests with both attachment orders, exercises
serial, mount, swap and protected-filesystem checks, and reads the Vault
sentinel again after reboot. The installation fixture exercises formatting,
offline closure import, UEFI boot and SSH authentication on disposable disks.
Boot the release ISO itself and confirm remote access on your hardware before
publishing a release.

## Recover an existing installation

From Minimal Live, mount the verified root and ESP as above. If the target
store still contains the release, run
`install.sh "$release" "$manifest_sha256" --repair-boot "$disk_by_id" "$serial"`
as root. It verifies the same disk and re-registers the release and bootloader.
Keep `release` and `SHA256SUMS` available even when the closure is retained only
on-disk. If the store is missing or damaged, use the full release and
`--install-mounted`. For a generation regression select the last good
generation in systemd-boot, then use `nixos-rebuild switch --rollback` when
appropriate. Capture hardware facts with `nixos-generate-config
--no-filesystems --show-hardware-config`, and review the generated module
against `hosts/laptop/hardware.nix`. Keep storage policy in `storage.nix`.

## Back up and restore state

Use a Restic repository on another machine or separate backup media. Create
it with `restic init` after exporting `RESTIC_REPOSITORY` and
`RESTIC_PASSWORD_FILE`. Store the password and credentials separately from
the laptop and backup media. Before replacement, stop stateful applications
or export their databases so that the captured files are consistent.

```bash
bash install/data.sh backup "$HOME/Documents" "$HOME/.ssh" /mnt/vault/data
bash install/data.sh check
bash install/data.sh restore "$snapshot_id" /path/to/new-restore-staging
```

Choose application state and secret paths explicitly. Include service state
or SSH host keys with a privileged backup when needed. Review the staged
restore before moving data back or reusing old SSH host keys. Backups retain
public and private SSH material only for paths passed to the script.

Vault ownership setup runs after the expected filesystem mounts. It creates
`data` and `lmstudio-models` for the primary user. For NVMe temperature,
percentage used, media errors and lifetime writes, run
`sudo smartctl -a /dev/disk/by-id/<disk>` or `sudo nvme smart-log <device>`.
The `smartd` journal records disk-health warnings.
