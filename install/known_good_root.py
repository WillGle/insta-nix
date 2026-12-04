#!/usr/bin/env python3
"""Create or rotate the approved known-good Nix GC root.

Plan is read-only. Apply requires root, validates the exact system closure, keeps
the current root until the replacement is recognized by Nix, and retains the
old root as `known-good.previous` for one rotation. It never runs GC.
"""
import argparse
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys

GCROOTS = Path("/nix/var/nix/gcroots")
ROOT_DIRECTORY = GCROOTS / "insta-nix"
CURRENT = ROOT_DIRECTORY / "known-good"
PREVIOUS = ROOT_DIRECTORY / "known-good.previous"
LOCK = Path("/run/insta-nix-known-good.lock")
SYSTEM_PREFIX = "/nix/store/"


class RootError(ValueError):
    """An unsafe path or failed postcondition."""


def _environment():
    return {"PATH": "/run/current-system/sw/bin:/usr/bin:/bin", "LC_ALL": "C"}


def _run(args, *, capture=False):
    try:
        return subprocess.run(args, check=True, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
                              stderr=subprocess.PIPE, timeout=120, env=_environment())
    except (OSError, subprocess.TimeoutExpired, subprocess.CalledProcessError) as exc:
        raise RootError("required Nix command failed") from exc


def validate_system(system):
    if not isinstance(system, str) or not system.startswith(SYSTEM_PREFIX):
        raise RootError("system must be an absolute Nix store path")
    if "/" in system[len(SYSTEM_PREFIX):]:
        raise RootError("system must be a top-level Nix store path")
    path = Path(system)
    if path.is_symlink() or not path.is_dir():
        raise RootError("system closure is unavailable or unsafe")
    if str(path.resolve(strict=True)) != system:
        raise RootError("system path must not resolve through a symlink")
    _run(["nix-store", "--verify-path", system])
    _run(["nix-store", "--query", "--requisites", system])
    return system


def _link_target(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    except OSError as exc:
        raise RootError("root path is unavailable") from exc
    import stat
    if not stat.S_ISLNK(info.st_mode):
        raise RootError("GC root is not a symbolic link")
    target = os.readlink(path)
    if not target.startswith(SYSTEM_PREFIX) or "/" in target[len(SYSTEM_PREFIX):]:
        raise RootError("GC root target is unsafe")
    return target


def _roots(system):
    result = _run(["nix-store", "--query", "--roots", system], capture=True)
    try:
        return result.stdout.decode("utf-8").splitlines()
    except UnicodeError as exc:
        raise RootError("invalid Nix root listing") from exc


def _recognized(path, system):
    return "{} -> {}".format(path, system) in _roots(system)


def _safe_directory():
    for parent in (GCROOTS, ROOT_DIRECTORY):
        try:
            info = parent.lstat()
        except FileNotFoundError:
            if parent == GCROOTS:
                raise RootError("Nix GC roots directory is unavailable")
            os.mkdir(parent, 0o755)
            info = parent.lstat()
        except OSError as exc:
            raise RootError("GC root directory is unavailable") from exc
        import stat
        if (not stat.S_ISDIR(info.st_mode) or info.st_uid != 0
                or stat.S_IMODE(info.st_mode) & 0o022):
            raise RootError("GC root directory must be root-owned and not group/world writable")


def plan(system):
    validate_system(system)
    current = _link_target(CURRENT)
    previous = _link_target(PREVIOUS)
    if current == system:
        action = "unchanged"
    elif current is None:
        action = "create"
    else:
        action = "rotate"
    return {"schema": 1, "mode": "plan", "system": system, "current": current,
            "previous": previous, "action": action, "writes": "none"}


def apply(system):
    if os.geteuid() != 0:
        raise RootError("GC root apply requires root")
    validate_system(system)
    _safe_directory()
    current = _link_target(CURRENT)
    if current == system and _recognized(CURRENT, system):
        return {"schema": 1, "mode": "apply", "system": system,
                "current": current, "previous": _link_target(PREVIOUS),
                "action": "unchanged"}
    lock_fd = os.open(LOCK, os.O_RDWR | os.O_CREAT | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX)
        current = _link_target(CURRENT)
        if current == system and _recognized(CURRENT, system):
            return {"schema": 1, "mode": "apply", "system": system,
                    "current": current, "previous": _link_target(PREVIOUS),
                    "action": "unchanged"}
        # Keep the replacement protected from the moment it is created.
        temporary = ROOT_DIRECTORY / ".known-good.new.{}".format(os.getpid())
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass
        try:
            _run(["nix-store", "--add-root", str(temporary), "--realise", system])
            if not _recognized(temporary, system):
                raise RootError("Nix did not recognize the candidate GC root")
            old = _link_target(CURRENT)
            if old is not None:
                os.replace(CURRENT, PREVIOUS)
            os.replace(temporary, CURRENT)
            if not _recognized(CURRENT, system):
                raise RootError("Nix did not recognize the rotated GC root")
            if old is not None and old != system and not _recognized(PREVIOUS, old):
                raise RootError("previous known-good generation is no longer protected")
            action = "create" if old is None else "rotate"
            return {"schema": 1, "mode": "apply", "system": system,
                    "current": system, "previous": old if old != system else _link_target(PREVIOUS),
                    "action": action}
        finally:
            try:
                temporary.unlink()
            except FileNotFoundError:
                pass
    finally:
        os.close(lock_fd)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Manage the approved known-good Nix GC root")
    parser.add_argument("action", choices=("plan", "apply"))
    parser.add_argument("--system", required=True, help="exact immutable NixOS system closure")
    args = parser.parse_args(argv)
    try:
        result = plan(args.system) if args.action == "plan" else apply(args.system)
    except RootError as exc:
        print("error: " + str(exc), file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
