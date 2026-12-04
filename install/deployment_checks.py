"""Read-only evidence checks for a future controlled deployment controller."""
import datetime
import os
from pathlib import Path
import re
import stat
import subprocess

import deployment_contract as contract
import orchestration_checks


def backup_fresh(report, repository_id, maximum_age, now):
    """Require the latest successful backup for the pinned repository."""
    if (not isinstance(report, dict) or type(report.get("schema")) is not int or report["schema"] != 1
            or report.get("result") != "success" or report.get("exit_code") != 0
            or not isinstance(report.get("backend"), dict) or report["backend"].get("repository_id") != repository_id
            or not isinstance(report.get("last_success_snapshot"), str)
            or not re.fullmatch(r"[0-9a-f]{64}", report["last_success_snapshot"])
            or type(maximum_age) is not int or maximum_age <= 0
            or not isinstance(now, datetime.datetime) or now.tzinfo is None):
        return False
    try:
        timestamp = datetime.datetime.strptime(report["last_success"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    except (KeyError, ValueError, TypeError):
        return False
    age = (now.astimezone(datetime.timezone.utc) - timestamp).total_seconds()
    return 0 <= age <= maximum_age


def gc_root_protects(system, approved_root):
    """Check a direct, root-owned GC root and confirm Nix recognizes it."""
    if not isinstance(system, str) or not contract.SYSTEM.fullmatch(system):
        raise ValueError("invalid known-good closure")
    root = Path(approved_root)
    if not root.is_absolute() or root.parent != Path("/nix/var/nix/gcroots/insta-nix"):
        raise ValueError("explicit insta-nix GC root required")
    try:
        parent = root.parent.lstat()
        link = root.lstat()
        if (not stat.S_ISDIR(parent.st_mode) or parent.st_uid != 0 or stat.S_IMODE(parent.st_mode) & 0o022
                or not stat.S_ISLNK(link.st_mode) or link.st_uid != 0 or os.path.realpath(root) != system):
            return False
        result = subprocess.run(["nix-store", "--query", "--roots", system], check=False,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                timeout=120, env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        expected = os.fsencode(str(root) + " -> " + system)
        return result.returncode == 0 and expected in result.stdout.splitlines()
    except (OSError, subprocess.TimeoutExpired):
        return False


def boot_entry_present(system, *, boot_root=Path("/boot")):
    """Check installed systemd-boot files; this cannot prove firmware boot."""
    if not isinstance(system, str) or not contract.SYSTEM.fullmatch(system):
        raise ValueError("invalid known-good closure")
    try:
        root = Path(boot_root)
        for path in (root, root / "EFI", root / "EFI/systemd", root / "loader", root / "loader/entries"):
            if path.is_symlink() or not path.is_dir():
                return False
        loader = orchestration_checks._read_regular(root / "EFI/systemd/systemd-bootx64.efi", 32 * 1024 * 1024)
        if not loader:
            return False
        entries = list((root / "loader/entries").glob("nixos-generation-*.conf"))
        if not entries or len(entries) > 512:
            return False
        return any(orchestration_checks.boot_entry_targets(orchestration_checks._read_regular(entry, 1024 * 1024), system)
                   for entry in entries)
    except (OSError, ValueError, orchestration_checks.CheckError):
        return False
