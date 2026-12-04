"""Stop the fixed activation service before any watchdog rollback."""
import os
from pathlib import Path
import subprocess

UNIT = "insta-nix-deployment-activation.service"
ENV = {"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"}


def _systemctl(*args):
    result = subprocess.run(["systemctl", *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, timeout=60, check=False, env=ENV)
    if result.returncode or len(result.stdout) > 4096:
        raise ValueError("systemd command failed")
    return result.stdout.decode("utf-8").strip()


def quiesce():
    """Require the managed unit to be stopped with its process group empty.

    The activation implementation must launch exclusively in this fixed unit
    with KillMode=control-group. An absent or ambiguous unit fails closed.
    """
    try:
        if _systemctl("show", UNIT, "--property=LoadState", "--value") != "loaded":
            return False
        if _systemctl("show", UNIT, "--property=KillMode", "--value") != "control-group":
            return False
        _systemctl("stop", UNIT)
        if _systemctl("show", UNIT, "--property=ActiveState", "--value") not in ("inactive", "failed"):
            return False
        group = _systemctl("show", UNIT, "--property=ControlGroup", "--value")
        if not group:
            return True
        if not group.startswith("/") or any(part in (".", "..") for part in group.split("/")):
            return False
        root = Path("/sys/fs/cgroup")
        events = root / group.lstrip("/") / "cgroup.events"
        if os.path.realpath(events) != str(events) or not events.is_file():
            return False
        lines = events.read_text(encoding="ascii").splitlines()
        return lines.count("populated 0") == 1 and not any(line == "populated 1" for line in lines)
    except (OSError, ValueError, UnicodeError, subprocess.TimeoutExpired):
        return False
