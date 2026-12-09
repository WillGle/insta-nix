# External developer tools

This page covers approved command-line tools that are **not** supplied by Nix.
Use it only when the upstream package is a Python or Node package and you have
verified its exact source and version.

Nix packages and per-project devShells are still the default. This mechanism is
the exception.

The declarative source of truth is `instaNix.developerTools.tools`. The list is
currently empty until owner decision O08. Add approved records to host policy
under `hosts/laptop/`. `modules/applications/developer-tools.nix` validates it.
Only the laptop host imports the module, so recovery and minimal systems do not
get these tools.

Evaluation and build never install a tool. The generated manifest is at
`/etc/insta-nix/developer-tools/manifest.json`.

> **The production list is empty until owner decision O08.** Do not add a real
> tool without an approved source and exact version. `codex-lb` is a known
> compatibility case. It does not authorize guessing its package name, source,
> or version.

## Use Nix first

Prefer these options, in order:

1. A nixpkgs package that is already in the system or Home Manager profile.
2. A pinned package in this repository.
3. A per-project `devShell` for project-local tools.
4. This reconciler, only for an approved external tool with a verified exact
   version.

Do not use `sudo pip`, `sudo npm -g`, a global `LD_LIBRARY_PATH`, or an
unpinned install script.

## Inventory fields

Each record is structured data. The manifest can never contain a shell
command, installer URL, credential, or package-manager token.

| Field | Type | Meaning |
|---|---|---|
| `name` | string | Stable command name under `<prefix>/bin` |
| `manager` | `uv` or `npm` | Structured package manager only |
| `package` | string | Verified upstream package name |
| `version` | string | Exact version. Ranges, tags, and `latest` are rejected. |
| `runtime` | `none` or `nix` | `none` by default. `nix` applies a scoped `with-nix-runtime`. |
| `enable` | bool | `false` by default. Only enabled records are reconciled. |

Names must be unique. uv packages must be Python package names, not paths.
Scoped npm packages must use `@scope/name`. Disabled records document
candidates without installing them.

Example shape (illustrative only, not an approved tool):

```nix
instaNix.developerTools.tools = [
  {
    name = "example";
    manager = "uv";
    package = "example";
    version = "1.2.3";
    runtime = "none";
    enable = false;
  }
];
```

## Reconcile tools

`developer-tools-reconcile` runs as the owning user. It refuses to run as root,
never uses `sudo`, and installs only into a user-owned prefix.

```bash
# Show the plan. This never installs anything or creates the prefix.
developer-tools-reconcile --plan

# Install missing approved tools into ~/.local, then verify them.
developer-tools-reconcile --apply

# Read the saved result.
developer-tools-reconcile --status
```

Test and recovery overrides:

| Option | Purpose |
|---|---|
| `--manifest PATH` | Use a different manifest |
| `--state-dir PATH` | Use a different state folder |
| `--prefix PATH` | Use a different install prefix |
| `--max-attempts N` | Change the retry limit |
| `--backoff-seconds N` | Change the retry delay |

`--sync-mismatches` is required to replace a tool whose installed version
differs from the manifest. Without it, `--apply` reports the mismatch and exits
without changing the tool.

## Install layout

- **uv:** `UV_TOOL_DIR=<prefix>/share/uv/tools` and
  `UV_TOOL_BIN_DIR=<prefix>/bin`, installed as `package==version`.
- **npm:** `npm install --global --prefix <prefix> package@version`. The
  package goes under `<prefix>/lib/node_modules/<package>`.

The default prefix is `$HOME/.local`. `--plan` and `--status` are read-only,
except that they write the status file. Only `--apply` creates the prefix.

Unmanaged tools already in the prefix are never removed. There is no
`--delete-data`, `--unused`, or automatic update operation.

`runtime = "nix"` wraps only that tool's install with the repository's scoped
`with-nix-runtime` helper. Keep `none` unless the tool really needs the Nix
runtime libraries. Never set a global `LD_LIBRARY_PATH`.

## Services

When at least one tool is enabled, the laptop host adds a Home Manager
user service and timer:

- `developer-tools-reconcile.service` runs
  `developer-tools-reconcile --apply` as the owning user. It sets `HOME` and
  `XDG_STATE_HOME` explicitly.
- `developer-tools-reconcile.timer` runs 3 minutes after the user manager
  starts and every 24 hours, with a 10-minute randomized delay.

There is no `Restart=` and no system-scope service. A network failure is saved
in the status file, but it cannot fail `nixos-rebuild switch`, boot, or
graphical login. If the manifest is empty, the timer is not added at all.

Installs are bounded: 3 attempts by default. The first delay is 5 seconds, then
it doubles up to 60 seconds. A per-user lock stops two applies from overlapping.

## Status and exit codes

The status file defaults to
`$XDG_STATE_HOME/insta-nix/developer-tools/status.json`, or
`$HOME/.local/state/insta-nix/developer-tools/status.json`.

It uses mode `0700` and contains:

- `result`
- `exit_code`
- `manifest`
- `prefix`
- `timestamp`
- `missing`
- `mismatches`
- `installed`
- `errors`

| Exit | Meaning |
|---|---|
| 0 | Success, plan, or status output |
| 1 | Invalid or unsafe manifest |
| 2 | Usage error, including running as root |
| 3 | Required package manager or runtime helper is missing |
| 4 | Installed version mismatch. Use `--sync-mismatches` to change it. |
| 5 | Network or install failure after bounded retries |
| 6 | Another reconciliation holds the lock |

Errors in the status file do not include package-manager output, so tokens and
credentials are not saved.

## Release validation

`scripts/release-smoke.sh` runs with the laptop closure on `PATH`. It checks
that:

- `uv --version` and `npm --version` resolve from the validated system.
- A native Node addon compiles against the closure's Node headers with `cc` and
  loads through `node`.

The reconciliation tests use fake `uv` and `npm` commands plus synthetic state.
They cover empty, missing, wrong-version, network-failure, missing-manager,
scoped-runtime, native-extension, status, lock, invalid, disabled, retention,
and production-manifest cases. They do not install a host tool or contact the
network.
