# Insta-Nix CLI

`insta-nix` is a thin entry point for the existing scripts. It defaults to the
checkout at `/etc/nixos`; `INSTA_NIX_ROOT` may point to another checkout. This
checkout supplies the invoked scripts, so use a trusted checkout. Run
`insta-nix --help` for the command list. `status --json` delegates to doctor.

Commands that can write require `--apply` immediately after the command.
Without it, build, backup, restore, sync, install, deploy, rollback and update
only produce a plan or call the corresponding read-only plan. The installer
also requires its existing action-specific approval and disk checks. Release
verification delegates to the existing verifier. Validation and build may use
the Nix store; build does not create a result symlink. Sync applies only the
existing reconciler's approved manifest.

The experimental deployment controller supports approved apply only when its
watchdog is explicitly enabled and the immutable packaged controller is present.
It has not passed full VM acceptance and must not be used in production.
After independently verifying SSH host identity and reconnecting, an authorized
operator can call the packaged deployment CLI with `--confirm`, the contract,
its approved digest, the recorded operation ID and state directory. It rechecks
health and deadline. `SSH_CONNECTION` is only an environment indicator and is
not cryptographic proof; SSH identity and operator authorization must be
verified independently. This flow has not been tested end to end. Manual rollback requests the watchdog with the exact approved contract digest.
`update --apply INPUT OLD_LOCK RESULT_JSON` prepares and validates a candidate
in a clean checkout using distinct, new absolute evidence paths; it does not
open a pull request or deploy. These operations must not
be assumed functional from the presence of command names. The CLI does not
replace the existing interfaces or grant privileges. See the
[archived ledger](../archive/STATUS-2026-12-10.md) for test coverage and
outstanding acceptance.
