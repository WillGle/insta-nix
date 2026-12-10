# Insta-Nix CLI

`insta-nix` dispatches to the existing scripts. It uses `/etc/nixos` by default.
Set `INSTA_NIX_ROOT` to use another checkout. Run `insta-nix --help` for the
command list.

Commands that can write require `--apply` immediately after the command.
Without it, they show a plan or refuse.

| Command | What it does |
|---|---|
| `status`, `doctor` | Run the read-only health check. |
| `inventory` | List block devices with `lsblk`. |
| `check` | Run `scripts/validate.sh`. |
| `build HOST` | Build one host closure. |
| `release ARGS` | Run `scripts/verify-release.sh`. |
| `install` | Open the verified installer menu. |
| `backup`, `restore` | Use `install/data.sh` and its plan mode. |
| `sync flatpak-user`, `sync flatpak-system`, `sync tools` | Run the existing reconciler. |
| `update --apply INPUT OLD_LOCK RESULT_JSON` | Prepare one dependency candidate. |

`install` does not accept `--apply`. Use `./install.sh --menu` directly, or
`make install`. The installer keeps its own disk checks and `ERASE <serial>`
confirmation.
