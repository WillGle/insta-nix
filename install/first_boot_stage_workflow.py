"""Connect verified staging to the private first-boot journal.

The caller must provide concrete, freshly checked secrets and Vault prerequisites.
This module does not decide enrollment or approve the final restore mapping.
"""

import hashlib
import json
import os
from pathlib import Path
import stat
import uuid

import first_boot_restore_stage as staging
import first_boot_state as state
import first_boot_step as step
import first_boot_version


def _binding_digest(binding):
    encoded = json.dumps(binding, sort_keys=True, separators=(",", ":")).encode()
    code = first_boot_version.code_digest("first_boot_stage_workflow.py", "first_boot_restore_stage.py",
                                          "first_boot_restore.py", "first_boot_state.py", "first_boot_step.py")
    return hashlib.sha256(b"first-boot-stage-v1\0" + encoded + code).hexdigest()


def _directory(path):
    candidate = Path(path)
    if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
        raise state.StateError("unsafe staging evidence directory")
    fd = os.open(candidate, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    info = os.fstat(fd)
    if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
        os.close(fd)
        raise state.StateError("staging evidence directory must be private")
    return fd


def _read_receipt(path):
    directory = _directory(path)
    try:
        try:
            fd = os.open("restore-stage.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
        except FileNotFoundError:
            return None
        try:
            info = os.fstat(fd)
            if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                    or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1 or info.st_size > 65536):
                raise state.StateError("unsafe staging evidence")
            with os.fdopen(fd, "r", encoding="utf-8") as handle:
                fd = None
                return json.load(handle, object_pairs_hook=state._pairs)
        finally:
            if fd is not None:
                os.close(fd)
    except (ValueError, UnicodeError) as exc:
        raise state.StateError("malformed staging evidence") from exc
    finally:
        os.close(directory)


def _write_receipt(path, receipt):
    directory = _directory(path)
    name = ".restore-stage-" + uuid.uuid4().hex
    fd = None
    try:
        fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            fd = None
            json.dump(receipt, handle, sort_keys=True, separators=(",", ":"))
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(name, "restore-stage.json", src_dir_fd=directory, dst_dir_fd=directory)
        os.fsync(directory)
    finally:
        if fd is not None:
            os.close(fd)
        try:
            os.unlink(name, dir_fd=directory)
        except FileNotFoundError:
            pass
        os.close(directory)


def verified_receipt(state_dir, snapshot, destination):
    """Reinspect journal and receipt without treating them as owner approval."""
    before = state.status(state_dir)
    receipt = _read_receipt(state_dir)
    if not isinstance(receipt, dict) or set(receipt) != {"binding", "evidence"}:
        raise state.StateError("staging receipt is unavailable")
    binding = receipt["binding"]
    if (not isinstance(binding, dict) or set(binding) != {"repositoryId", "snapshot", "destination", "dataTool"}
            or not isinstance(binding["repositoryId"], str) or not state.DIGEST.fullmatch(binding["repositoryId"])
            or binding["snapshot"] != snapshot or binding["destination"] != destination
            or not isinstance(binding["dataTool"], str) or not staging.DATA_TOOL.fullmatch(binding["dataTool"])):
        raise state.StateError("staging receipt differs from requested snapshot or path")
    digest = _binding_digest(binding)
    task = before["tasks"]["restore-stage"]
    if task.get("status") != "complete" or task.get("inputDigest") != digest:
        raise state.StateError("staging is not complete for these inputs")
    evidence = receipt["evidence"]
    if (not isinstance(evidence, dict) or evidence.get("snapshot") != snapshot
            or evidence.get("staging") != destination or not staging.contents_match(evidence)):
        raise state.StateError("staged content no longer matches receipt")
    if state.status(state_dir) != before or _read_receipt(state_dir) != receipt:
        raise state.StateError("staging evidence changed during inspection")
    return {"repositoryId": binding["repositoryId"], "snapshot": snapshot,
            "stagingSha256": evidence["stagingSha256"]}


def run(*, state_dir, data_tool, snapshot, destination, environment, prerequisites):
    """Stage once and verify recorded content, never overwrite partial output."""
    repository_id = environment.get("INSTA_NIX_BACKUP_REPOSITORY_ID") if isinstance(environment, dict) else None
    if not isinstance(repository_id, str) or not state.DIGEST.fullmatch(repository_id):
        raise state.StateError("a pinned backup repository ID is required")
    if (not isinstance(data_tool, str) or not staging.DATA_TOOL.fullmatch(data_tool)
            or not isinstance(snapshot, str) or not staging.SNAPSHOT.fullmatch(snapshot)
            or not isinstance(destination, str) or not destination.startswith("/")):
        raise state.StateError("invalid staging operation inputs")
    binding = {"repositoryId": repository_id, "snapshot": snapshot,
               "destination": destination, "dataTool": data_tool}
    digest = _binding_digest(binding)

    def verify():
        receipt = _read_receipt(state_dir)
        if not isinstance(receipt, dict) or set(receipt) != {"binding", "evidence"} or receipt["binding"] != binding:
            return False
        evidence = receipt["evidence"]
        if not isinstance(evidence, dict) or evidence.get("snapshot") != snapshot or evidence.get("staging") != destination:
            return False
        return staging.contents_match(evidence)

    def apply():
        evidence = staging.stage(data_tool=data_tool, snapshot=snapshot,
                                 destination=destination, environment=environment)
        _write_receipt(state_dir, {"binding": binding, "evidence": evidence})

    return step.run_step(state_dir, "restore-stage", digest, apply=apply, verify=verify,
                         prerequisites=prerequisites)
