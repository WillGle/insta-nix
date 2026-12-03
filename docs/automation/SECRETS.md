# Runtime secrets

Status: C01 implementation complete, production enrollment **BLOCKED** pending
owner action. The module is disabled by default and the production inventory is
empty.

Backend decision (O05): **sops-nix + age**, approved by the owner. The
`sops-nix` flake input is pinned to the immutable revision
`github:Mic92/sops-nix/d5abe5e53200ad48254e8e6bd95e6cef94e66577`; `nixpkgs`
follows the host input.

## Design

- Nix options carry **metadata only**: runtime paths, purpose, application,
  required flag, owner, group, mode, sops file/key/format, and restart units.
  No plaintext credential, password hash, private key, token, or Wi-Fi PSK is
  stored in an option.
- Decrypted credentials live under `/run` (or `/run/secrets-for-users` for a
  wired password hash). The age private key lives outside the Nix store, the
  repository, the Vault, and the public ISO.
- sops-nix installs secrets from a systemd unit. The `sops-install-guard`
  wrapper records status and always exits `0`, so a missing key or failed
  decryption blocks only operations that explicitly call `secret-check`.
- `secret-check` verifies a credential file exists, is a non-empty regular
  file, and has the declared owner/group/mode. It never reads or prints file
  contents.
- `sops-install-guard` checks the age key path, key permissions, manifest, and
  installer path before invoking the pinned `sops-install-secrets`. Its output
  is discarded so upstream errors cannot leak values.
- Any encrypted sops file may be committed after owner approval; it contains
  ciphertext only. The age private key must never be committed.

## Components

| Path | Purpose |
|---|---|
| `modules/system/secrets/options.nix` | Typed options, allowed purposes/modes, duplicate-path and password-hash assertions, generated metadata manifest |
| `modules/system/secrets/default.nix` | Runtime tools, `/etc/insta-nix/secrets/manifest.json`, password-hash wiring, optional sops import |
| `modules/system/secrets/sops.nix` | sops-nix mapping, age-only enforcement, boot-safe guard unit |
| `modules/system/secrets/assets/secret-check.sh` | Consumer credential check and status writer |
| `modules/system/secrets/assets/sops-install-guard.sh` | Boot-safe provisioning wrapper |
| `tests/secrets.nix` | Typed-option, manifest, wiring, and synthetic no-leak checks |
| `tests/secrets-runtime.nix`, `tests/secrets-runtime-test.sh` | Real sops encryption/decryption, guard statuses, consumer checks, rotation/recovery |

## Declaring credentials

```nix
instaNix.secrets = {
  enable = true;
  defaultSopsFile = ./secrets/production.yaml;
  secrets = {
    restic-password = {
      purpose = "restic-password";
      application = "restic";
      mode = "0400";
      restartUnits = [ "restic-backup.service" ];
    };
    wifi-home = {
      purpose = "wifi";
      application = "networkmanager";
      required = false;
      mode = "0440";
      group = "networkmanager";
    };
  };
};
```

Allowed purposes: `password-hash`, `restic-password`, `restic-remote`, `wifi`,
`vpn`, `api-token`, `service-credential`. Only explicitly managed applications
should receive credentials. Allowed modes are `0400`, `0440`, `0600`, and
`0640`; group/world write and world access are rejected.

`defaultSopsFormat` defaults to `yaml`. A secret may override `sopsFile`,
`sopsKey`, or `format`. `instaNix.secrets.enable` defaults to `false`, so the
production host evaluates with an empty inventory until the owner approves
enrollment.

### Password hash

`passwordHash` is optional and does not change the login configuration unless
`wire = true`:

```nix
instaNix.secrets.passwordHash = {
  user = "will";
  secret = "will-password-hash";
  wire = true; # only after the credential is enrolled and verified
};
```

A wired hash must resolve to a path below `/run/secrets-for-users/`; sops-nix
provisions it before users are created. There is no empty or hardcoded default
password. Never auto-change a login password or SSH host key during rebuild.
Leave `wire = false` until the owner has enrolled and verified the hash.

## Bootstrap versus runtime

Bootstrap material:

- age private key at `/var/lib/sops-nix/key.txt` (default), directory
  `0700 root:root`, file `0600 root:root`;
- encrypted sops file committed after approval;
- optional public age recipient in reviewed configuration.

Runtime material: decrypted files under `/run/secrets` or
`/run/secrets-for-users`, with declared owner/group/mode. Runtime files are
recreated at boot and never copied into the repository or Nix store.

The guard rejects a key file that grants group or other access. The age private
key must not be stored beside the encrypted configuration, in the Vault backup
set, or on the public ISO.

## Enrollment checklist (owner action)

Production enrollment is blocked until the owner supplies the age identity and
approves the secret inventory. No real credential is currently enrolled.

1. Generate the age identity on a trusted off-host system with a restrictive
   umask. Keep it out of shell history, chat, and the repository.
2. Record the public recipient (`age-keygen -y key.txt`). A public key may be
   committed after owner approval.
3. Transfer the private key to the host over a secure channel and install it at
   `/var/lib/sops-nix/key.txt` with owner `root`, group `root`, mode `0600`.
4. Create the sops file encrypted to the approved recipient. Populate only the
   inventory entries the owner approved. Never place plaintext in the file,
   argv, environment dumps, or logs.
5. Declare the metadata entries (`purpose`, `application`, path, owner, group,
   mode, restart units) and set `defaultSopsFile`. Keep `enable = false` until
   the owner signs off.
6. Enable the module, build without switching, then switch or reboot. Verify
   `/run/insta-nix/secrets/status.json` reports `ready` and run `secret-check`
   for each dependent application.
7. Back up the age private key encrypted, off-device, separate from the Vault
   backup and the ISO. Record where the backup is stored and who can recover
   it; do not record the key itself in this document.

Useful commands (never print decrypted values):

```console
sudo install -d -m 0700 -o root -g root /var/lib/sops-nix
sudo install -m 0600 -o root -g root key.txt /var/lib/sops-nix/key.txt
secret-check --manifest /etc/insta-nix/secrets/manifest.json --application restic
jq . /run/insta-nix/secrets/status.json
```

## Rotation and revocation

1. Generate a new age identity off-host and add its public recipient to the
   approved recipient list.
2. Re-encrypt the sops data key for the new recipient set
   (`sops updatekeys`), or rotate the data key (`sops rotate -i`) when a key is
   being removed.
3. Install the new private key at `/var/lib/sops-nix/key.txt` with mode `0600`,
   then rebuild/restart consumers. Confirm the guard reports `ready` and each
   consumer passes `secret-check`.
4. Remove the old recipient from the recipient list, rotate the data key again
   so the old identity cannot decrypt the current file, and update the
   encrypted file in the repository.
5. Revoke the old provider credentials if compromise is suspected: Restic
   password and remote credentials, API tokens, VPN/Wi-Fi credentials, and
   service passwords. Re-enroll them through their provider, then update the
   sops file.
6. Verify revocation with a synthetic or throwaway identity: the old key must
   fail to decrypt; the current key must succeed. Destroy the old private key
   after the owner confirms recovery access.

## Recovery on a blank disk

The public ISO never contains the age private key.

1. Boot the recovery/install environment and perform the normal install from
   `docs/guides/INSTALL.md`.
2. Restore the repository and the encrypted sops file. Do not restore plaintext
   credentials.
3. Restore the age private key from its off-device encrypted backup to
   `/var/lib/sops-nix/key.txt` (`root:root`, `0600`).
4. Complete `nixos-install` and boot. The guard attempts decryption; check
   `status.json`, then run `secret-check` for each consumer before starting
   dependent operations.
5. If the key backup is unavailable, generate a new age identity, re-encrypt
   the sops file, and reissue provider credentials. Interactive OAuth/MFA
   authorizations must be repeated manually.
6. Restic data recovery remains a separate operation; the Restic password and
   remote credentials must be recovered or reissued before restore begins.

## Missing credentials and boot behavior

- `sops-install-guard` exits `0` for `ready`, `blocked`, and `failed`, and
  writes metadata-only status to `/run/insta-nix/secrets/status.json`.
- `secret-check` exits `0` when selected required credentials are usable, `3`
  when a required credential is missing, `4` for metadata/file-type mismatch,
  `5` for an empty credential, and `2` for usage or manifest errors. Optional
  missing credentials are reported but do not fail.
- Only dependent operations should call `secret-check`. Evaluation, builds, and
  unrelated boot units continue when credentials are absent.
- A missing credential never falls back to a default, empty, or previously
  cached plaintext value.

## Interactive OAuth and MFA

The following classes cannot be enrolled unattended and must not bypass their
provider flows: Signal device linking, Tailscale authentication, browser
sessions, OAuth device-code or consent flows, and MFA-protected provider
consoles. For these, this module records only the inventory entry and status.
The owner completes the interactive flow on the host. If the provider issues a
refresh token or device credential that may be stored, enroll it through the
normal sops process; otherwise repeat the flow after recovery. Do not script
around MFA, scrape session stores, or copy another device's credentials.

## Tests

```console
nix build --no-link .#checks.x86_64-linux.secrets
nix build --no-link .#checks.x86_64-linux.secrets-runtime
```

`secrets` covers typed options, rejected modes/paths/purposes, duplicate paths,
manifest shape, sops-nix mapping, age-only enforcement, password-hash wiring,
and absence of a synthetic marker from generated metadata.

`secrets-runtime` creates temporary synthetic age keys and sops ciphertext at
test time and exercises real encryption/decryption. It covers missing key,
wrong key permissions, invalid identity, malformed/unencrypted/missing sops
files, guard blocked/ready/failed statuses, real user-mode provisioning into a
consumer path, `secret-check` success/missing/optional/wrong-mode/wrong-owner/
empty/non-regular/filter/manifest errors, rotation with old-key rejection,
off-device key backup recovery, and absence of the synthetic marker from logs,
status, manifests, ciphertext, and tools. No real secret is inspected.

Production enrollment is still an owner action and is recorded as **BLOCKED**
in `docs/automation/STATUS.md`.
