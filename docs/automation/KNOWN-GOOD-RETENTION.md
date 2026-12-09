# Known-good retention plan

The weekly Nix garbage collector remains enabled. A deployment plan requires a
root-owned direct GC root at `/nix/var/nix/gcroots/insta-nix/known-good` that
Nix itself reports as protecting the exact known-good system path. The current
implementation verifies that condition; it does **not** create, rotate or remove
that root. No automatic enrollment is implied by this document.

Before approving a deployment, the owner must identify the known-good immutable
system, verify its closure and working boot entry, and arrange its GC root
through an approved host-specific procedure. Run the E02 plan and require
`known-good-root`, `known-good-closure` and `known-good-boot-entry` to pass.
A missing, changed, unrecognized or unsafe root blocks deployment and rollback.
Do not replace or remove the old root merely because a candidate is built or
activated. A new known-good selection requires a separate owner decision after
health, reboot and recovery acceptance; ensure uninterrupted protection of the
old generation until the replacement is independently protected and verified.
This repository does not yet implement the root rotation procedure.

A Nix GC root protects store paths and their closure; it does not retain a
release bundle stored outside the Nix store. Retain the signed bundle, external
trust anchor and independent verification material in the approved artifact
store, including a known-good copy outside the laptop. Verify the retained
copy and its recovery before considering old artifacts for removal. Artifact
backend, quota and retention policy still depend on owner decisions in
the [archived ledger](../archive/STATUS-2026-12-10.md). Do not publish, prune
or remove production artifacts as
part of this plan.
