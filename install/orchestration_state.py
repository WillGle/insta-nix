"""D04 journal primitives; callers must revalidate hardware and release state.

This module does not invoke an installer, touch a block device, or authorize an
installation. Journal state is a record, never evidence of current postconditions.
"""

import contextlib
import datetime
import fcntl
import json
import os
import re
import stat
import uuid

import orchestration_remote as remote

PHASES = (
    "plan", "release", "preflight", "authorization", "prepare", "mount",
    "install", "reconnect", "verify", "handoff",
)
RESULTS = ("started", "complete", "failed")
MAX_JOURNAL = 16384
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
BY_ID = re.compile(r"/dev/disk/by-id/[A-Za-z0-9._:+-]+\Z")
# Preserve the baseline stable tag convention and accept the release workflow's
# separately approved release-stable tags. The signed verifier still binds the
# exact tag supplied by the operator; this pattern alone confers no trust.
TAG = re.compile(r"(?:release-)?stable-[A-Za-z0-9][A-Za-z0-9._-]{0,127}\Z")


class JournalError(ValueError):
    """State, lock, or journal security validation failed."""


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise JournalError("duplicate JSON key")
        result[key] = value
    return result


def _string(value, name, maximum=256):
    if not isinstance(value, str) or not value or len(value) > maximum:
        raise JournalError("invalid " + name)
    if any(ord(c) < 32 or ord(c) == 127 for c in value):
        raise JournalError("invalid " + name)
    return value


def validate_binding(binding):
    """Validate the complete immutable, non-secret operation binding."""
    keys = {"releaseSha", "stableTag", "manifestSha256", "inventorySha256",
            "diskById", "diskSerial", "profile", "backupApproval", "sshHost",
            "sshUser", "sshPort", "knownHostsSha256", "remoteBundle", "reconnectTimeout",
            "trustAnchorSha256", "signerIdentity"}
    if not isinstance(binding, dict) or set(binding) != keys:
        raise JournalError("invalid binding fields")
    for name in keys - {"sshPort", "reconnectTimeout"}:
        _string(binding[name], name)
    if not HEX40.fullmatch(binding["releaseSha"]):
        raise JournalError("invalid release SHA")
    if not TAG.fullmatch(binding["stableTag"]):
        raise JournalError("invalid stable tag")
    if not HEX64.fullmatch(binding["manifestSha256"]):
        raise JournalError("invalid manifest digest")
    if not HEX64.fullmatch(binding["inventorySha256"]):
        raise JournalError("invalid inventory digest")
    if not BY_ID.fullmatch(binding["diskById"]):
        raise JournalError("invalid disk by-id")
    if binding["profile"] != "laptop-base":
        raise JournalError("unsupported target profile")
    if not HEX64.fullmatch(binding["knownHostsSha256"]):
        raise JournalError("invalid known-hosts digest")
    if (not HEX64.fullmatch(binding["trustAnchorSha256"])
            or not re.fullmatch(r"[A-Za-z0-9._@+-]{1,128}", binding["signerIdentity"])):
        raise JournalError("invalid release trust binding")
    try:
        remote.validate_target(binding["sshHost"], binding["sshUser"], binding["sshPort"],
                               binding["remoteBundle"], binding["manifestSha256"], binding["reconnectTimeout"])
    except remote.RemoteError as exc:
        raise JournalError("invalid reconnect binding") from exc
    return binding


def validate_state(state):
    if not isinstance(state, dict) or set(state) != {
        "schema", "operationId", "binding", "phase", "result", "updatedAt"
    }:
        raise JournalError("invalid journal fields")
    if type(state["schema"]) is not int or state["schema"] != 1:
        raise JournalError("unsupported journal schema")
    operation_id = _string(state["operationId"], "operation UUID", 36)
    try:
        parsed = uuid.UUID(operation_id)
    except ValueError as exc:
        raise JournalError("invalid operation UUID") from exc
    if str(parsed) != operation_id or parsed.version != 4:
        raise JournalError("operation UUID must be canonical version 4")
    validate_binding(state["binding"])
    if state["phase"] not in PHASES or state["result"] not in RESULTS:
        raise JournalError("invalid phase or result")
    timestamp = _string(state["updatedAt"], "timestamp", 32)
    try:
        parsed_time = datetime.datetime.strptime(timestamp, "%Y-%m-%dT%H:%M:%SZ")
    except ValueError as exc:
        raise JournalError("invalid UTC timestamp") from exc
    if parsed_time.strftime("%Y-%m-%dT%H:%M:%SZ") != timestamp:
        raise JournalError("noncanonical UTC timestamp")
    return state


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def new_state(binding):
    validate_binding(binding)
    return validate_state({"schema": 1, "operationId": str(uuid.uuid4()),
                           "binding": dict(binding), "phase": "plan",
                           "result": "started", "updatedAt": now()})


def transition(state, phase, result, *, resume=False, approval=None, inspected=False, reauthorize=False):
    """Construct a legal next state, without checking external postconditions.

    Starting prepare requires a fresh operation-specific approval and is never
    allowed on resume. No transition returns to any earlier phase. Interrupted
    prepare requires independent inspection before it can be marked complete.
    The caller must verify postconditions immediately before completing a phase.
    """
    validate_state(state)
    if phase not in PHASES or result not in RESULTS:
        raise JournalError("invalid next phase or result")
    current = PHASES.index(state["phase"])
    target = PHASES.index(phase)
    if (reauthorize and not resume and state["phase"] == "authorization" and phase == "authorization"
            and state["result"] in ("failed", "complete") and result == "started"):
        # Explicit preparation must repeat all checks and obtain a fresh
        # operation-specific confirmation before moving to prepare.
        pass
    elif (resume and state["phase"] in ("plan", "release", "preflight", "reconnect", "verify", "handoff")
            and phase == state["phase"] and
            ((state["result"] == "failed" and result == "started")
             or (state["result"] == "complete" and result == "failed"))):
        # These phases only inspect trusted inputs and hardware. The caller
        # must perform the checks again; this is never a destructive retry.
        pass
    elif (resume and inspected and state["phase"] == "mount" and phase == "mount"
            and state["result"] == "failed" and result == "started"):
        # Only a caller that inspected every existing target mount can retry
        # the missing mount steps; this transition never permits formatting.
        pass
    elif (resume and inspected and state["phase"] == "install" and phase == "install"
            and state["result"] == "failed" and result == "started"):
        # The caller must revalidate release and mounts before retrying the
        # existing idempotent installer. This never permits disk preparation.
        pass
    elif (resume and inspected and state["phase"] in ("prepare", "mount", "install")
            and phase == state["phase"]
            and state["result"] in ("started", "failed") and result == "complete"):
        # Only fresh, independent phase-specific inspection can justify this
        # transition. It never invokes or approves preparation.
        pass
    elif target == current:
        if state["result"] != "started" or result not in ("complete", "failed"):
            raise JournalError("invalid same-phase transition")
        if resume and phase == "prepare":
            raise JournalError("interrupted preparation needs independent inspection")
    elif target == current + 1:
        if state["result"] != "complete" or result != "started":
            raise JournalError("previous phase is not complete")
        if phase == "prepare":
            if resume:
                raise JournalError("resume may never start destructive preparation")
            expected = {"operationId": state["operationId"],
                        "diskSerial": state["binding"]["diskSerial"],
                        "manifestSha256": state["binding"]["manifestSha256"]}
            if approval != expected:
                raise JournalError("fresh destructive approval does not match operation")
    else:
        raise JournalError("phase skipping or reversal is forbidden")
    updated = dict(state)
    updated.update(phase=phase, result=result, updatedAt=now())
    return validate_state(updated)


def _safe_regular(fd, description):
    info = os.fstat(fd)
    if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
            or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1):
        raise JournalError("unsafe " + description)
    return info


@contextlib.contextmanager
def locked_directory(path):
    """Lock a pre-existing private directory, rejecting symlink traversal.

    The caller must separately prove this directory is on storage physically
    distinct from the target disk before calling this function.
    """
    path = os.path.abspath(path)
    if os.path.realpath(path) != path:
        raise JournalError("journal path contains a symlink")
    directory = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    lock = None
    try:
        info = os.fstat(directory)
        if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise JournalError("journal directory must be owned by the caller and mode 0700")
        lock = os.open("lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK,
                       0o600, dir_fd=directory)
        _safe_regular(lock, "lock file")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise JournalError("operation is locked") from exc
        yield directory
    finally:
        if lock is not None:
            os.close(lock)
        os.close(directory)


def read_state(directory):
    fd = os.open("journal.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    try:
        info = _safe_regular(fd, "journal")
        if info.st_size > MAX_JOURNAL:
            raise JournalError("journal is too large")
        with os.fdopen(fd, "r", encoding="utf-8") as handle:
            fd = None
            try:
                state = json.load(handle, object_pairs_hook=_unique_pairs)
            except (json.JSONDecodeError, UnicodeError) as exc:
                raise JournalError("malformed journal") from exc
        return validate_state(state)
    finally:
        if fd is not None:
            os.close(fd)


def read_status(path):
    """Read a complete atomic journal without creating a lock or any files."""
    path = os.path.abspath(path)
    directory_path, name = os.path.split(path)
    if name != "journal.json" or os.path.realpath(directory_path) != directory_path:
        raise JournalError("invalid journal path")
    directory = os.open(directory_path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(directory)
        if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise JournalError("journal directory must be owned by the caller and mode 0700")
        return read_state(directory)
    finally:
        os.close(directory)


def write_state(directory, state, *, expected=None, resume=False, approval=None, inspected=False, reauthorize=False):
    """Write and fsync atomically; reject identity change or unexpected state."""
    validate_state(state)
    if expected is not None:
        validate_state(expected)
        if read_state(directory) != expected:
            raise JournalError("journal changed since inspection")
        if (state["operationId"] != expected["operationId"]
                or state["binding"] != expected["binding"]):
            raise JournalError("operation binding is immutable")
        permitted = transition(expected, state["phase"], state["result"],
                               resume=resume, approval=approval, inspected=inspected, reauthorize=reauthorize)
        if any(state[key] != permitted[key] for key in state if key != "updatedAt"):
            raise JournalError("invalid journal transition")
    else:
        if state["phase"] != "plan" or state["result"] != "started":
            raise JournalError("new journal must start at plan")
        try:
            os.stat("journal.json", dir_fd=directory, follow_symlinks=False)
        except FileNotFoundError:
            pass
        else:
            raise JournalError("journal already exists")
    temp = ".journal-" + uuid.uuid4().hex
    fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                 0o600, dir_fd=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            fd = None
            json.dump(state, handle, sort_keys=True, separators=(",", ":"))
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp, "journal.json", src_dir_fd=directory, dst_dir_fd=directory)
        os.fsync(directory)
    finally:
        if fd is not None:
            os.close(fd)
        try:
            os.unlink(temp, dir_fd=directory)
        except FileNotFoundError:
            pass
