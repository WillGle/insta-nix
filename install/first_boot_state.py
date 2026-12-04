"""Durable first-boot task state; this module never runs provisioning steps."""

import contextlib
import datetime
import fcntl
import json
import os
import re
import stat
import uuid

TASKS = ("base", "secrets", "vault", "deployment", "system-apps", "user-apps",
         "tools", "restore-stage", "restore-review", "restore-apply", "acceptance")
DEPENDENCIES = {
    "base": (), "secrets": ("base",), "vault": ("base",),
    "deployment": ("base", "secrets", "vault"),
    "system-apps": ("deployment",), "user-apps": ("deployment",),
    "tools": ("deployment",), "restore-stage": ("secrets", "vault"),
    "restore-review": ("restore-stage",), "restore-apply": ("restore-review",),
    "acceptance": ("deployment", "system-apps", "user-apps", "tools", "restore-apply"),
}
DIGEST = re.compile(r"[0-9a-f]{64}\Z")


class StateError(ValueError):
    """First-boot state is invalid, unsafe, or not eligible to advance."""


def _timestamp():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise StateError("duplicate state key")
        result[key] = value
    return result


def validate(state):
    if not isinstance(state, dict) or set(state) != {"schema", "tasks"} or type(state["schema"]) is not int or state["schema"] != 1:
        raise StateError("invalid first-boot state schema")
    tasks = state["tasks"]
    if not isinstance(tasks, dict) or any(task not in TASKS for task in tasks):
        raise StateError("invalid first-boot task")
    for record in tasks.values():
        if not isinstance(record, dict) or set(record) != {"inputDigest", "status", "updatedAt"}:
            raise StateError("invalid first-boot task record")
        if not isinstance(record["inputDigest"], str) or not DIGEST.fullmatch(record["inputDigest"]):
            raise StateError("invalid first-boot input digest")
        if record["status"] not in ("started", "failed", "complete"):
            raise StateError("invalid first-boot task status")
        try:
            parsed = datetime.datetime.strptime(record["updatedAt"], "%Y-%m-%dT%H:%M:%SZ")
        except (ValueError, TypeError) as exc:
            raise StateError("invalid first-boot timestamp") from exc
        if parsed.strftime("%Y-%m-%dT%H:%M:%SZ") != record["updatedAt"]:
            raise StateError("invalid first-boot timestamp")
    return state


@contextlib.contextmanager
def locked_directory(path):
    path = os.path.abspath(path)
    if os.path.realpath(path) != path:
        raise StateError("state directory contains a symlink")
    directory = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    lock = None
    try:
        info = os.fstat(directory)
        if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise StateError("state directory must be owner-controlled and mode 0700")
        lock = os.open("first-boot.lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK,
                       0o600, dir_fd=directory)
        info = os.fstat(lock)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1:
            raise StateError("unsafe first-boot lock")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise StateError("first-boot operation is locked") from exc
        yield directory
    finally:
        if lock is not None:
            os.close(lock)
        os.close(directory)


def read(directory):
    try:
        fd = os.open("first-boot.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    except FileNotFoundError:
        return {"schema": 1, "tasks": {}}
    try:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1 or info.st_size > 65536):
            raise StateError("unsafe first-boot state")
        with os.fdopen(fd, "r", encoding="utf-8") as handle:
            fd = None
            try:
                return validate(json.load(handle, object_pairs_hook=_pairs))
            except (ValueError, UnicodeError) as exc:
                raise StateError("malformed first-boot state") from exc
    finally:
        if fd is not None:
            os.close(fd)


def status(path):
    """Read state without creating files; recorded completion is not live proof."""
    path = os.path.abspath(path)
    if os.path.realpath(path) != path:
        raise StateError("state directory contains a symlink")
    directory = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(directory)
        if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise StateError("state directory must be owner-controlled and mode 0700")
        current = read(directory)
    finally:
        os.close(directory)
    return {"schema": 1, "liveVerification": "not-run", "tasks": {
        name: current["tasks"].get(name, {"status": "pending"}) for name in TASKS
    }}


def update(directory, state, task, digest, status, *, invalidate=False):
    """Persist an explicit transition; callers own verification and approvals."""
    validate(state)
    if task not in TASKS or not isinstance(digest, str) or not DIGEST.fullmatch(digest):
        raise StateError("invalid task or input digest")
    if status not in ("started", "failed", "complete") or read(directory) != state:
        raise StateError("state changed or status is invalid")
    old = state["tasks"].get(task)
    if status != "started" and (not old or old["inputDigest"] != digest or old["status"] != "started"):
        raise StateError("only a started task can finish")
    if status == "started" and old and old["status"] == "complete" and old["inputDigest"] == digest and not invalidate:
        raise StateError("task already complete for these inputs")
    result = {"schema": 1, "tasks": dict(state["tasks"])}
    if status == "started":
        # A rerun may change its outputs. Remove all downstream completion
        # records atomically rather than allowing stale evidence to survive.
        invalidated = {task}
        while True:
            following = invalidated | {name for name, deps in DEPENDENCIES.items() if invalidated.intersection(deps)}
            if following == invalidated:
                break
            invalidated = following
        for dependent in invalidated - {task}:
            result["tasks"].pop(dependent, None)
    result["tasks"][task] = {"inputDigest": digest, "status": status, "updatedAt": _timestamp()}
    name = ".first-boot-" + uuid.uuid4().hex
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            fd = None
            json.dump(result, handle, sort_keys=True, separators=(",", ":"))
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(name, "first-boot.json", src_dir_fd=directory, dst_dir_fd=directory)
        os.fsync(directory)
    finally:
        if fd is not None:
            os.close(fd)
        try:
            os.unlink(name, dir_fd=directory)
        except FileNotFoundError:
            pass
    return result


def invalidate(directory, state, task, digest):
    """Record an explicit revalidation failure before re-running a task."""
    current = update(directory, state, task, digest, "started", invalidate=True)
    return update(directory, current, task, digest, "failed")
