"""Durable deployment state transitions; no activation or rollback is performed."""
import datetime
import json
import os
import re
import stat
import uuid

import first_boot_state as storage

PHASES = {"prepared", "armed", "activating", "health-check", "committed", "rolling-back", "rolled-back", "rollback-failed"}
TRANSITIONS = {
    None: {"prepared"}, "prepared": {"armed"}, "armed": {"activating", "rolling-back"},
    "activating": {"health-check", "rolling-back"}, "health-check": {"committed", "rolling-back"},
    "rolling-back": {"rolled-back", "rollback-failed"}, "rollback-failed": {"rolling-back"},
    "committed": {"rolling-back"}, "rolled-back": set(),
}
OPERATION = re.compile(r"[0-9a-f]{32}\Z")


def transition(current, operation, digest, phase, deadline):
    """Return a validated next record; the caller must persist it atomically."""
    if not isinstance(operation, str) or not OPERATION.fullmatch(operation):
        raise storage.StateError("invalid deployment operation")
    if not isinstance(digest, str) or not storage.DIGEST.fullmatch(digest):
        raise storage.StateError("invalid deployment contract digest")
    if type(deadline) is not int or deadline <= 0:
        raise storage.StateError("invalid watchdog deadline")
    if phase not in PHASES:
        raise storage.StateError("invalid deployment phase")
    if current is not None:
        if (not isinstance(current, dict) or set(current) != {"schema", "operation", "contractSha256", "phase", "deadline", "updatedAt"}
                or type(current["schema"]) is not int or current["schema"] != 1
                or current["operation"] != operation or current["contractSha256"] != digest
                or current["deadline"] != deadline or current["phase"] not in PHASES):
            raise storage.StateError("deployment state does not match operation")
    previous = None if current is None else current["phase"]
    if phase not in TRANSITIONS[previous]:
        raise storage.StateError("invalid deployment transition")
    return {"schema": 1, "operation": operation, "contractSha256": digest, "phase": phase,
            "deadline": deadline, "updatedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}


def read(directory_fd):
    try:
        fd = os.open("deployment.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory_fd)
    except FileNotFoundError:
        return None
    try:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o600
                or info.st_nlink != 1 or info.st_size > 65536):
            raise storage.StateError("unsafe deployment state")
        with os.fdopen(fd, "r", encoding="utf-8") as handle:
            fd = None
            value = json.load(handle, object_pairs_hook=storage._pairs)
        if (not isinstance(value, dict) or set(value) != {"schema", "operation", "contractSha256", "phase", "deadline", "updatedAt"}
                or type(value["schema"]) is not int or value["schema"] != 1
                or not isinstance(value["operation"], str) or not OPERATION.fullmatch(value["operation"])
                or not isinstance(value["contractSha256"], str) or not storage.DIGEST.fullmatch(value["contractSha256"])
                or value["phase"] not in PHASES or type(value["deadline"]) is not int or value["deadline"] <= 0):
            raise storage.StateError("invalid deployment state")
        try:
            parsed = datetime.datetime.strptime(value["updatedAt"], "%Y-%m-%dT%H:%M:%SZ")
            if parsed.strftime("%Y-%m-%dT%H:%M:%SZ") != value["updatedAt"]:
                raise ValueError("noncanonical timestamp")
        except (ValueError, TypeError) as exc:
            raise storage.StateError("invalid deployment timestamp") from exc
        return value
    except (ValueError, UnicodeError) as exc:
        raise storage.StateError("malformed deployment state") from exc
    finally:
        if fd is not None:
            os.close(fd)


def advance_locked(directory_fd, current, operation, digest, phase, deadline):
    """Advance while the caller owns the journal lock."""
    if read(directory_fd) != current:
        raise storage.StateError("deployment state changed")
    result = transition(current, operation, digest, phase, deadline)
    name = ".deployment-" + uuid.uuid4().hex
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory_fd)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            fd = None
            json.dump(result, handle, sort_keys=True, separators=(",", ":"))
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(name, "deployment.json", src_dir_fd=directory_fd, dst_dir_fd=directory_fd)
        os.fsync(directory_fd)
    finally:
        if fd is not None:
            os.close(fd)
        try:
            os.unlink(name, dir_fd=directory_fd)
        except FileNotFoundError:
            pass
    return result


def advance(path, operation, digest, phase, deadline):
    """Advance under an exclusive private lock and fsync the replacement."""
    with storage.locked_directory(path) as directory_fd:
        return advance_locked(directory_fd, read(directory_fd), operation, digest, phase, deadline)


def status(path):
    """Inspect an existing private state directory without creating a lock."""
    absolute = os.path.abspath(path)
    if os.path.realpath(absolute) != absolute:
        raise storage.StateError("deployment state directory contains a symlink")
    try:
        directory_fd = os.open(absolute, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except FileNotFoundError:
        return {"schema": 1, "state": "not-initialized", "liveVerification": "not-run"}
    try:
        info = os.fstat(directory_fd)
        if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise storage.StateError("deployment state directory must be private")
        current = read(directory_fd)
        return {"schema": 1, "state": current or "not-initialized", "liveVerification": "not-run"}
    finally:
        os.close(directory_fd)
