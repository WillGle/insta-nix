# External developer tools

Use this file for approved command-line tools that are **not** provided by
Nix. Nix packages and per-project devShells remain the default; this mechanism
exists only for tools whose upstream distribution is a Python or Node package
and whose exact source and version have been verified.

The declarative source of truth is `instaNix.developerTools.tools` in
`profiles/workstation.nix`, validated by
`modules/applications/developer-tools.nix`. The module is imported only by the
workstation profile, so recovery and minimal systems do not inherit it.
Evaluation and build never install a tool. The generated manifest is available
at `/etc/insta-nix/developer-tools/manifest.json`.

**The production list is empty until owner decision O08.** Do not add a real
tool record without an approved source and exact version. `codex-lb` is a known
compatibility case, not an authorization to guess its package name, source, or
version.

## Nix first

Prefer, in order:

1. A nixpkgs package already in the system or Home Manager profile.
2. A pinned package in the repository.
3. A per-project `devShell` for project-local tooling.
4. This reconciler, only for an approved external tool with a verified exact
   version.

Do not use `sudo pip`, `sudo npm -g`, a global `LD_LIBRARY_PATH`, or an
unpinned install script.

## Inventory

Each record is structured data. The manifest can never carry a shell command,
installer URL, credentials, or package-manager token.

| Field | Type | Meaning |
|---|---|---|
| `name` | string | Stable command name exposed under `<prefix>/bin` |
| `manager` | `uv` or `npm` | Structured package manager only |
| `package` | string | Verified upstream package identifier |
| `version` | string | Exact version; ranges, tags, and `latest` are rejected |
| `runtime` | `none` or `nix` | `none` by default; `nix` applies scoped `with-nix-runtime` |
| `enable` | bool | `false` by default; only enabled records are reconciled |

Names must be unique. uv packages must be Python package names, not paths.
Scoped npm packages must use `@scope/name`. Disabled records document
candidates without installing them.

Example shape (illustrative only; not approved tool content):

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

## Reconciliation

`developer-tools-reconcile` runs as the owning user. It refuses to run as root,
never uses `sudo`, and installs only into a user-owned prefix.

```bash
# Report only; never installs or creates the prefix.
developer-tools-reconcile --plan

# Install missing approved tools into ~/.local, then verify.
developer-tools-reconcile --apply

# Read the persisted result.
developer-tools-reconcile --status
```

Overrides exist for tests and recovery: `--manifest PATH`, `--state-dir PATH`,
`--prefix PATH`, `--max-attempts N`, and `--backoff-seconds N`.
`--sync-mismatches` is required to replace a tool whose installed version
differs from the manifest; without it, `--apply` reports the mismatch and exits
without changing the tool.

Install layout:

- uv: `UV_TOOL_DIR=<prefix>/share/uv/tools` and
  `UV_TOOL_BIN_DIR=<prefix>/bin`, installed as `package==version`.
- npm: `npm install --global --prefix <prefix> package@version`, with the
  package at `<prefix>/lib/node_modules/<package>`.

The default prefix is `$HOME/.local`. `--plan` and `--status` are read-only
apart from the persisted status file; only `--apply` creates the prefix.
Unmanaged tools already in the prefix are never removed. There is no
`--delete-data`, `--unused`, or automatic update operation.

`runtime = "nix"` wraps only that tool's install with the repository's scoped
`with-nix-runtime` helper. Keep `none` unless the tool is verified to need the
Nix runtime libraries; never set a global `LD_LIBRARY_PATH`.

## Services

When at least one tool is enabled, the workstation profile imports a Home
Manager user service and timer:

- `developer-tools-reconcile.service` runs `developer-tools-reconcile --apply`
  as the owning user, with explicit `HOME` and `XDG_STATE_HOME`.
- `developer-tools-reconcile.timer` runs 3 minutes after the user manager
  starts and every 24 hours, with a 10-minute randomized delay.

There is no `Restart=` and no system-scope service. A network failure is
recorded in the status file but cannot fail `nixos-rebuild switch`, boot, or
graphical login. With an empty manifest, the timer is not imported at all.

Installs are bounded: 3 attempts by default with an initial 5-second delay,
doubled and capped at 60 seconds. A per-user lock prevents concurrent applies.

## Status and exit codes

The status file defaults to
`$XDG_STATE_HOME/insta-nix/developer-tools/status.json` (or
`$HOME/.local/state/insta-nix/developer-tools/status.json`). It is mode `0700`
and contains `result`, `exit_code`, `manifest`, `prefix`, `timestamp`,
`missing`, `mismatches`, `installed`, and `errors`.

| Exit | Meaning |
|---|---|
| 0 | Success, plan, or status output |
| 1 | Invalid or unsafe manifest |
| 2 | Usage error, including running as root |
| 3 | Required package manager or runtime helper is missing |
| 4 | Installed version mismatch; use `--sync-mismatches` to change it |
| 5 | Network or install failure after bounded retries |
| 6 | Another reconciliation holds the lock |

Errors in the status file do not include package-manager output, so tokens or
credentials are not persisted.

## Release validation

`scripts/release-smoke.sh` runs with the laptop closure on `PATH` and verifies:

- `uv --version` and `npm --version` resolve from the validated system.
- A native Node addon compiles against the closure's Node headers with `cc`
  and loads through `node`.

The reconciliation tests use fake `uv`/`npm` executables and synthetic state.
They cover empty, missing, wrong-version, network-failure, missing-manager,
scoped-runtime, native-extension, status, lock, invalid, disabled, retention,
and production-manifest cases without installing a host tool or contacting a
network.
