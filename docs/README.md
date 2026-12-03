# Documentation

Tracked docs live here. Local-only notes go in `docs/internal/`, which is
git-ignored.

## Start here

- [`guides/INSTALL.md`](./guides/INSTALL.md) — install NixOS from an existing
  Linux.
- [`guides/HOST_ONBOARDING.md`](./guides/HOST_ONBOARDING.md) — add a host.
- [`automation/DOCTOR.md`](./automation/DOCTOR.md) — read-only health and
  inventory report.
- [`automation/SECRETS.md`](./automation/SECRETS.md) — runtime secrets,
  enrollment, rotation, and recovery.
- [`automation/BACKUP.md`](./automation/BACKUP.md) — disabled-by-default C02
  Restic policy, scheduling, source allowlist, mount identity, status, recovery.
- [`automation/APPLICATION-SNAPSHOTS.md`](./automation/APPLICATION-SNAPSHOTS.md) —
  C03 application-consistent SQLite/Atomic Note/Screen Time/Flatpak staging.
- [`automation/RETENTION-AND-RESTORE.md`](./automation/RETENTION-AND-RESTORE.md) —
  C04 weekly full checks, monthly staged drills, tier-B retention, safe pruning.
- [`automation/TODO.md`](./automation/TODO.md) — consolidated remaining work
  after D04.
- [`../modules/README.md`](../modules/README.md) — module ownership.

## Guides

- [`guides/HARDWARE_BENCHMARK.md`](./guides/HARDWARE_BENCHMARK.md) — repeatable
  CPU, GPU, storage, and LLM benchmarks.
- [`guides/LOCAL_LLM.md`](./guides/LOCAL_LLM.md) — local LLM workflow on
  laptop.
- [`FLATPAK.md`](./FLATPAK.md) — Flatpak and non-nixpkgs package inventory.
- [`DEVELOPER-TOOLS.md`](./DEVELOPER-TOOLS.md) — approved external uv/npm tool
  reconciliation.
- [`YAZI_USAGE.md`](./YAZI_USAGE.md) — Yazi keys and file-manager integrations.
- [`ATOMIC_NOTE_USAGE.md`](./ATOMIC_NOTE_USAGE.md) — Waybar task queue.
- Rofi apps and Screen Time — [upstream docs](https://github.com/WillGle/rofi-hub).

## Archive

- [`archive/REMOTE_MIGRATION.md`](./archive/REMOTE_MIGRATION.md) — legacy remote
  migration note.

ROCm investigation notes are kept local-only and are not tracked.
