"""Prepare an approved deployment journal; activation is not implemented."""
import hashlib
import json
import os
import uuid

import deployment_contract as contract
import deployment_state as journal
import deployment_watchdog_runner as runner
import first_boot_state as state


def _ensure_evidence(directory_fd, name, content):
    """Install complete evidence without replacing an existing name."""
    temporary = ".evidence-" + uuid.uuid4().hex
    file_fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                      0o600, dir_fd=directory_fd)
    try:
        with os.fdopen(file_fd, "wb") as stream:
            file_fd = None
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        try:
            os.link(temporary, name, src_dir_fd=directory_fd, dst_dir_fd=directory_fd, follow_symlinks=False)
        except FileExistsError:
            if runner.private_file(directory_fd, name) != content:
                raise state.StateError("existing deployment evidence differs")
    finally:
        if file_fd is not None:
            os.close(file_fd)
        try:
            os.unlink(temporary, dir_fd=directory_fd)
        except FileNotFoundError:
            pass


def prepare(directory, approved, inventory_bytes, host_bytes, approval, now, *, preflight, watchdog_ready, clock):
    """Bind immutable inputs and arm only after independent read-only checks.

    The caller supplies the fresh preflight and verifies the timer is running in
    both the current and candidate systems. This function does not start a timer,
    activate a generation, or grant approval on its own.
    """
    digest = contract.digest(approved)
    if not isinstance(approval, str) or approval != digest:
        raise state.StateError("exact contract digest approval required")
    if type(now) is not int or now < 1 or not callable(preflight) or not callable(watchdog_ready) or not callable(clock):
        raise state.StateError("invalid deployment preparation")
    if not isinstance(inventory_bytes, bytes) or not isinstance(host_bytes, bytes):
        raise state.StateError("identity evidence must be bytes")
    if len(inventory_bytes) > 1048576 or len(host_bytes) > 1048576:
        raise state.StateError("identity evidence too large")
    if (hashlib.sha256(inventory_bytes).hexdigest() != approved["inventorySha256"]
            or hashlib.sha256(host_bytes).hexdigest() != approved["hostIdentitySha256"]):
        raise state.StateError("identity evidence does not match contract")
    try:
        inventory = json.loads(inventory_bytes, object_pairs_hook=state._pairs)
        host = json.loads(host_bytes, object_pairs_hook=state._pairs)
    except (ValueError, UnicodeError) as exc:
        raise state.StateError("invalid identity evidence") from exc
    if (not isinstance(inventory, dict) or not isinstance(host, dict) or inventory.get("identity") != host
            or not isinstance(host.get("osWholeDiskById"), str) or not isinstance(host.get("osSerial"), str)):
        raise state.StateError("identity evidence mismatch")
    encoded = (json.dumps(approved, sort_keys=True, separators=(",", ":")) + "\n").encode()
    with state.locked_directory(directory) as fd:
        existing = journal.read(fd)
        if existing is not None and (existing["phase"] != "prepared" or existing["contractSha256"] != digest):
            raise state.StateError("deployment journal already exists")
        if preflight() is not True or watchdog_ready() is not True:
            raise state.StateError("preflight or watchdog readiness failed")
        current_time = clock()
        if type(current_time) is not int or current_time < now or current_time >= now + approved["watchdogSeconds"]:
            raise state.StateError("deployment deadline expired during preparation")
        for name, content in (("contract.json", encoded), ("inventory.json", inventory_bytes),
                              ("host-identity.json", host_bytes)):
            _ensure_evidence(fd, name, content)
        os.fsync(fd)
        if existing is None:
            operation = uuid.uuid4().hex
            deadline = now + approved["watchdogSeconds"]
            current = journal.advance_locked(fd, None, operation, digest, "prepared", deadline)
        else:
            operation, deadline = existing["operation"], existing["deadline"]
            if current_time >= deadline:
                raise state.StateError("prepared deployment deadline expired")
            current = existing
        # Durable evidence and journal writes may take longer than the remaining
        # watchdog window. Never arm against a stale or backward-moving clock.
        armed_time = clock()
        if type(armed_time) is not int or armed_time < current_time or armed_time >= deadline:
            raise state.StateError("deployment deadline expired before arming")
        return journal.advance_locked(fd, current, operation, digest, "armed", deadline)
