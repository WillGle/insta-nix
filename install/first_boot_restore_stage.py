"""Stage an explicitly selected snapshot through the existing C04 interface.

This helper never applies restored data to live destinations. Its caller must
perform enrollment, prerequisite checks and authorization before invoking it.
"""

import os
from pathlib import Path
import re
import stat
import subprocess

from first_boot_restore import RestorePlanError, _canonical_existing, _inspect_tree

SNAPSHOT = re.compile(r"[0-9a-f]{64}\Z")
DATA_TOOL = re.compile(r"/nix/store/[a-z0-9]{32}-[^/\s]+/bin/insta-nix-data\Z")


def stage(*, data_tool, snapshot, destination, environment):
    """Restore and verify one snapshot into a new directory under private staging.

    Return only after C04 reports successful `restic restore --verify`. A
    failed or interrupted restore is deliberately left in place for review;
    the caller must not reuse or automatically delete that partial directory.
    Credentials are inherited only via the supplied environment, never argv.
    """
    if not isinstance(data_tool, str) or not DATA_TOOL.fullmatch(data_tool):
        raise RestorePlanError("approved C04 store executable is required")
    if not isinstance(snapshot, str) or not SNAPSHOT.fullmatch(snapshot):
        raise RestorePlanError("a full explicit snapshot ID is required")
    if not isinstance(destination, str) or not destination.startswith("/"):
        raise RestorePlanError("staging destination must be absolute")
    target = Path(destination)
    if str(target) != destination or target == Path("/") or any(part in (".", "..") for part in target.parts):
        raise RestorePlanError("invalid staging destination")
    parent = _canonical_existing(target.parent)
    if (parent == Path("/") or parent == Path("/nix/store") or Path("/nix/store") in parent.parents
            or parent == Path("/mnt/vault") or Path("/mnt/vault") in parent.parents):
        raise RestorePlanError("staging parent is not allowed")
    info = parent.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
        raise RestorePlanError("staging parent must be private and owned by caller")
    if os.path.lexists(target):
        raise RestorePlanError("staging destination already exists")
    if not isinstance(environment, dict) or not environment.get("RESTIC_REPOSITORY") or not environment.get("RESTIC_PASSWORD_FILE"):
        raise RestorePlanError("enrolled backup environment is required")
    if "RESTIC_PASSWORD" in environment or "RESTIC_PASSWORD_COMMAND" in environment:
        raise RestorePlanError("credentials must use a file")
    if environment.get("INSTA_NIX_BACKUP_TEST_FIXTURE", "0") not in ("", "0"):
        raise RestorePlanError("test-only backup overrides are not allowed")
    try:
        subprocess.run([data_tool, "restore", snapshot, destination], check=True,
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=7200, env=environment)
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
        raise RestorePlanError("staged restore failed; inspect the partial directory") from exc
    try:
        info = target.lstat()
    except OSError as exc:
        raise RestorePlanError("staged restore produced no directory") from exc
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid():
        raise RestorePlanError("staged restore directory has unsafe identity")
    fingerprint = _inspect_tree(target, allow_symlinks=True)
    return {"schema": 1, "snapshot": snapshot, "staging": destination,
            "verification": "restic-restore-verify", "stagingSha256": fingerprint, "approved": False}


def contents_match(evidence):
    """Recheck content against supplied evidence; this does not authenticate it."""
    if (not isinstance(evidence, dict) or set(evidence) != {"schema", "snapshot", "staging", "verification", "stagingSha256", "approved"}
            or type(evidence["schema"]) is not int or evidence["schema"] != 1
            or not isinstance(evidence["snapshot"], str) or not SNAPSHOT.fullmatch(evidence["snapshot"])
            or evidence["verification"] != "restic-restore-verify" or evidence["approved"] is not False
            or not isinstance(evidence["stagingSha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", evidence["stagingSha256"])):
        raise RestorePlanError("invalid staging evidence")
    path = _canonical_existing(evidence["staging"])
    if not path.is_dir():
        raise RestorePlanError("staging directory is unavailable")
    return _inspect_tree(path, allow_symlinks=True) == evidence["stagingSha256"]
