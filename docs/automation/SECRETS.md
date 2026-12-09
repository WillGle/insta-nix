# Runtime secrets

Status: C01 is implemented. Production enrollment is **BLOCKED** until the
owner acts. The module is disabled by default, and the production inventory is
empty.

Backend decision (O05): **sops-nix + age**, approved by the owner. The
`sops-nix` flake input is pinned to
`github:Mic92/sops-nix/d5abe5e53200ad48254e8e6bd95e6cef94e66577`. `nixpkgs`
follows the host input.

## How it works

- Nix options hold **metadata only**: runtime paths, purpose, application,
  required flag, owner, group, mode, sops file/key/format, and restart units.
- No plaintext credential, password hash, private key, token, or Wi-Fi PSK is
  stored in an option.
- Decrypted files live under `/run`, or `/run/secrets-for-users` for a wired
  password hash.
- The age private key stays outside the Nix store, the repository, Vault, and
  the public ISO.
- sops-nix installs secrets from a systemd unit.
- `sops-install-guard` records status and always exits `0`. A missing key or
  failed decryption blocks only operations that call `secret-check`.
- `secret-check` verifies that a credential file exists, is a non-empty regular
  file, and has the declared owner, group, and mode. It never reads or prints
  file contents.
- `sops-install-guard` checks the age key path, key permissions, manifest, and
  installer path before it runs the pinned `sops-install-secrets`. Its output
  is discarded so upstream errors cannot leak values.
- You may commit an encrypted sops file after owner approval. It contains
  ciphertext only. Never commit the age private key.

## Components

| Path | Purpose |
|---|---|
| `modules/system/secrets/options.nix` | Typed options, allowed purposes and modes, duplicate-path and password-hash checks, metadata manifest |
| `modules/system/secrets/default.nix` | Runtime tools, `/etc/insta-nix/secrets/manifest.json`, password-hash wiring, optional sops import |
| `modules/system/secrets/sops.nix` | sops-nix mapping, age-only enforcement, boot-safe guard unit |
| `modules/system/secrets/assets/secret-check.sh` | Consumer credential check and status writer |
| `modules/system/secrets/assets/sops-install-guard.sh` | Boot-safe provisioning wrapper |
| `tests/secrets.nix` | Typed options, manifest, wiring, and synthetic no-leak checks |
| `tests/secrets-runtime.nix`, `tests/secrets-runtime-test.sh` | Real sops encryption/decryption, guard status, consumer checks, rotation, and recovery |

## Declare a credential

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

Allowed purposes:

- `password-hash`
- `restic-password`
- `restic-remote`
- `wifi`
- `vpn`
- `api-token`
- `service-credential`

Give credentials only to applications you explicitly manage.

Allowed modes are `0400`, `0440`, `0600`, and `0640`. Group or world write,
and world access, are rejected.

`defaultSopsFormat` is `yaml` by default. A secret may override `sopsFile`,
`sopsKey`, or `format`.

`instaNix.secrets.enable` defaults to `false`, so the production host evaluates
with an empty inventory until the owner approves enrollment.

### Password hash

`passwordHash` is optional. It does not change the login config unless
`wire = true`.

```nix
instaNix.secrets.passwordHash = {
  user = "will";
  secret = "will-password-hash";
  wire = true; # only after the credential is enrolled and verified
};
```

A wired hash must resolve to a path below `/run/secrets-for-users/`. sops-nix
provisions it before users are created. There is no empty or hardcoded default
password.

Never auto-change a login password or SSH host key during a rebuild. Leave
`wire = false` until the owner has enrolled and verified the hash.

## Bootstrap versus runtime

Bootstrap material:

- age private key at `/var/lib/sops-nix/key.txt` (default)
- directory `0700 root:root`
- file `0600 root:root`
- the encrypted sops file, committed after approval
- an optional public age recipient in reviewed config

Runtime material is the decrypted files under `/run/secrets` or
`/run/secrets-for-users`, with the declared owner, group, and mode. These files
are recreated at boot and never copied into the repository or Nix store.

The guard rejects a key file that gives group or other access. The age private
key must not sit beside the encrypted config, in the Vault backup set, or on
the public ISO.

## Enrollment checklist (owner action)

Production enrollment is blocked until the owner supplies the age identity and
approves the secret inventory. No real credential is enrolled today.

1. Generate the age identity on a trusted off-host system with a restrictive
   umask. Keep it out of shell history, chat, and the repository.
2. Record the public recipient with `age-keygen -y key.txt`. You may commit the
   public key after owner approval.
3. Transfer the private key to the host over a secure channel. Install it at
   `/var/lib/sops-nix/key.txt` as `root:root`, mode `0600`.
4. Create the sops file encrypted to the approved recipient. Add only the
   inventory entries the owner approved. Never put plaintext in the file,
   command line, environment dumps, or logs.
5. Declare the metadata entries: purpose, application, path, owner, group,
   mode, and restart units. Set `defaultSopsFile`. Keep `enable = false` until
   the owner signs off.
6. Enable the module. Build without switching, then switch or reboot. Check
   that `/run/insta-nix/secrets/status.json` reports `ready`. Run
   `secret-check` for each dependent application.
7. Back up the age private key encrypted and off-device. Keep it separate from
   the Vault backup and the ISO. Record where the backup is and who can recover
   it. Do not record the key itself in this document.

Useful commands (never print decrypted values):

```console
sudo install -d -m 0700 -o root -g root /var/lib/sops-nix
sudo install -m 0600 -o root -g root key.txt /var/lib/sops-nix/key.txt
secret-check --manifest /etc/insta-nix/secrets/manifest.json --application restic
jq . /run/insta-nix/secrets/status.json
```

## Rotation and revocation

1. Generate a new age identity off-host. Add its public recipient to the
   approved list.
2. Re-encrypt the sops data key for the new recipient set with
   `sops updatekeys`. If you are removing a key, rotate the data key with
   `sops rotate -i`.
3. Install the new private key at `/var/lib/sops-nix/key.txt` with mode `0600`.
   Rebuild or restart consumers. Confirm the guard reports `ready` and each
   consumer passes `secret-check`.
4. Remove the old recipient. Rotate the data key again so the old identity
   cannot decrypt the current file. Update the encrypted file in the repo.
5. If you suspect compromise, revoke the old provider credentials: Restic
   password and remote credentials, API tokens, VPN/Wi-Fi credentials, and
   service passwords. Re-enroll them with the provider, then update the sops
   file.
6. Verify with a synthetic or throwaway identity. The old key must fail to
   decrypt, and the current key must succeed. Destroy the old private key after
   the owner confirms recovery access.

## Recovery on a blank disk

The public ISO never contains the age private key.

1. Boot the recovery or install environment. Do a normal install from
   [`INSTALL.md`](../guides/INSTALL.md).
2. Restore the repository and the encrypted sops file. Do not restore plaintext
   credentials.
3. Restore the age private key from its off-device encrypted backup to
   `/var/lib/sops-nix/key.txt` as `root:root`, mode `0600`.
4. Finish `nixos-install` and boot. The guard tries to decrypt. Check
   `status.json`, then run `secret-check` for each consumer before starting
   dependent operations.
5. If the key backup is unavailable, generate a new age identity, re-encrypt
   the sops file, and reissue provider credentials. Interactive OAuth and MFA
   authorizations must be repeated by hand.
6. Restic data recovery is separate. Recover or reissue the Restic password and
   remote credentials before restore starts.

## Missing credentials and boot behavior

- `sops-install-guard` exits `0` for `ready`, `blocked`, and `failed`. It writes
  metadata-only status to `/run/insta-nix/secrets/status.json`.
- `secret-check` exit codes:

  | Code | Meaning |
  |---|---|
  | `0` | Selected required credentials are usable |
  | `2` | Usage or manifest error |
  | `3` | A required credential is missing |
  | `4` | Metadata or file type mismatch |
  | `5` | The credential file is empty |

  Optional missing credentials are reported but do not fail.
- Only dependent operations should call `secret-check`. Evaluation, builds, and
  unrelated boot units continue when credentials are absent.
- A missing credential never falls back to a default, empty, or previously
  cached plaintext value.

## Interactive OAuth and MFA

These flows cannot be enrolled unattended. Do not bypass the provider:

- Signal device linking
- Tailscale authentication
- browser sessions
- OAuth device-code or consent flows
- MFA-protected provider consoles

The module records only the inventory entry and status. The owner completes the
flow on the host.

If the provider issues a refresh token or device credential that may be stored,
enroll it through the normal sops process. Otherwise, repeat the flow after
recovery.

Do not script around MFA, scrape session stores, or copy another device's
credentials.

## Tests

```console
nix build --no-link .#checks.x86_64-linux.secrets
nix build --no-link .#checks.x86_64-linux.secrets-runtime
```

`secrets` covers:

- typed options
- rejected modes, paths, and purposes
- duplicate paths
- manifest shape
- sops-nix mapping
- age-only enforcement
- password-hash wiring
- no synthetic marker in generated metadata

`secrets-runtime` creates temporary synthetic age keys and sops ciphertext at
test time. It exercises real encryption and decryption and covers:

- missing key
- wrong key permissions
- invalid identity
- malformed, unencrypted, or missing sops files
- guard `blocked`, `ready`, and `failed` status
- real user-mode provisioning
- `secret-check` success, missing, optional, wrong mode, wrong owner, empty,
  non-regular, filter, and manifest errors
- rotation with old-key rejection
- off-device key backup recovery
- no synthetic marker in logs, status, manifests, ciphertext, or tools

No real secret is inspected. Production enrollment is still an owner action,
recorded as **BLOCKED** in the
[archived ledger](../archive/STATUS-2026-12-10.md).
