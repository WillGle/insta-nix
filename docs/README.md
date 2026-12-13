# Documentation

This folder holds the tracked documentation. Put local-only notes in
`docs/internal/`, which Git ignores.

## Start here

| Topic | Document |
|---|---|
| Install NixOS (minimal or verified release) | [`guides/INSTALL.md`](./guides/INSTALL.md) |
| Add a custom host | [`guides/HOST_ONBOARDING.md`](./guides/HOST_ONBOARDING.md) |
| Check machine health and inventory | [`automation/DOCTOR.md`](./automation/DOCTOR.md) |
| Set up runtime secrets | [`automation/SECRETS.md`](./automation/SECRETS.md) |
| Set up Restic backups | [`automation/BACKUP.md`](./automation/BACKUP.md) |
| Understand backup snapshots | [`automation/APPLICATION-SNAPSHOTS.md`](./automation/APPLICATION-SNAPSHOTS.md) |
| Understand retention and restore drills | [`automation/RETENTION-AND-RESTORE.md`](./automation/RETENTION-AND-RESTORE.md) |
| Check the current status | [`automation/STATUS.md`](./automation/STATUS.md) |
| See the short backlog | [`automation/TODO.md`](./automation/TODO.md) |
| Use the `insta-nix` CLI | [`automation/CLI.md`](./automation/CLI.md) |
| Operate and recover a machine | [`automation/RUNBOOK.md`](./automation/RUNBOOK.md) |
| Update dependencies | [`automation/DEPENDENCY-UPDATES.md`](./automation/DEPENDENCY-UPDATES.md) |
| Understand module ownership | [`../modules/README.md`](../modules/README.md) |
| Understand the layer rules | [`ARCHITECTURE.md`](./ARCHITECTURE.md) |

## Guides

| Topic | Document |
|---|---|
| CPU, GPU, storage, and LLM benchmarks | [`guides/HARDWARE_BENCHMARK.md`](./guides/HARDWARE_BENCHMARK.md) |
| Run local LLMs on the laptop | [`guides/LOCAL_LLM.md`](./guides/LOCAL_LLM.md) |
| Flatpak and other non-nixpkgs apps | [`FLATPAK.md`](./FLATPAK.md) |
| External uv and npm tools | [`DEVELOPER-TOOLS.md`](./DEVELOPER-TOOLS.md) |
| Yazi keys and features | [`YAZI_USAGE.md`](./YAZI_USAGE.md) |
| Keyboard shortcuts across sway/tmux/nvim/shell | [`KEYMAPS.md`](./KEYMAPS.md) |
| Atomic Note task queue | [`ATOMIC_NOTE_USAGE.md`](./ATOMIC_NOTE_USAGE.md) |
| Rofi apps and Screen Time | [Upstream docs](https://github.com/WillGle/rofi-hub) |

ROCm investigation notes are local-only and are not tracked.
