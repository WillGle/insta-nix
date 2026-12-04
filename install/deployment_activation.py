"""Guarded activation journal transitions; no system switch is performed."""
import deployment_contract as contract
import deployment_state as journal
import first_boot_state as state


def _bound(current, approved, expected_phase):
    digest = contract.digest(approved)
    if current is None or current["contractSha256"] != digest or current["phase"] != expected_phase:
        raise state.StateError("deployment phase or contract does not match")
    return digest


def _time(clock):
    value = clock()
    if type(value) is not int or value < 0:
        raise state.StateError("invalid deployment clock")
    return value


def begin(directory, approved, *, clock, revalidate):
    """Claim activation only if evidence is still valid and time remains."""
    if not callable(clock) or not callable(revalidate):
        raise state.StateError("activation callbacks required")
    # Do not hold the journal lock over potentially slow evidence checks: an
    # expired watchdog must be able to claim rollback while these are running.
    if revalidate() is not True:
        raise state.StateError("activation preconditions failed")
    with state.locked_directory(directory) as fd:
        current = journal.read(fd)
        digest = _bound(current, approved, "armed")
        if _time(clock) >= current["deadline"]:
            raise state.StateError("activation deadline expired")
        return journal.advance_locked(fd, current, current["operation"], digest, "activating", current["deadline"])


def complete(directory, approved, *, clock, verify, remote_confirmed):
    """Commit only a healthy generation observed before the deadline.

    Verification runs outside the lock so a timed-out watchdog can roll back.
    The journal and clock are checked again under lock before committing; a
    watchdog that already claimed rollback always wins.
    """
    if not callable(clock) or not callable(verify) or not callable(remote_confirmed):
        raise state.StateError("activation callbacks required")
    with state.locked_directory(directory) as fd:
        current = journal.read(fd)
        digest = _bound(current, approved, "activating")
        if _time(clock) >= current["deadline"]:
            raise state.StateError("activation deadline expired")
        current = journal.advance_locked(fd, current, current["operation"], digest, "health-check", current["deadline"])
    try:
        healthy = verify(approved["system"], approved["healthPolicy"]) is True
    except Exception:
        healthy = False
    if not healthy:
        raise state.StateError("candidate health verification failed")
    # A healthy local service and default route cannot prove the operator can
    # reconnect. Leave the watchdog armed until independent confirmation exists.
    if remote_confirmed() is not True:
        return current
    with state.locked_directory(directory) as fd:
        current = journal.read(fd)
        digest = _bound(current, approved, "health-check")
        if _time(clock) >= current["deadline"]:
            raise state.StateError("activation deadline expired during health check")
        return journal.advance_locked(fd, current, current["operation"], digest, "committed", current["deadline"])


def request_rollback(directory, approved):
    """Durably request watchdog rollback after an activation failure."""
    digest = contract.digest(approved)
    with state.locked_directory(directory) as fd:
        current = journal.read(fd)
        if current is None or current["contractSha256"] != digest:
            raise state.StateError("deployment contract does not match")
        if current["phase"] in ("rolling-back", "rollback-failed", "rolled-back"):
            return False
        if current["phase"] not in ("activating", "health-check"):
            raise state.StateError("deployment is not in activation")
        journal.advance_locked(fd, current, current["operation"], digest, "rolling-back", current["deadline"])
        return True


def confirm(directory, approved, operation, *, clock, verify):
    """Commit a locally healthy candidate after an operator reconnects."""
    if not callable(clock) or not callable(verify) or not isinstance(operation, str):
        raise state.StateError("invalid remote confirmation")
    with state.locked_directory(directory) as fd:
        current = journal.read(fd)
        digest = _bound(current, approved, "health-check")
        if current["operation"] != operation or _time(clock) >= current["deadline"]:
            raise state.StateError("operation differs or deadline expired")
    try:
        healthy = verify(approved["system"], approved["healthPolicy"]) is True
    except Exception:
        healthy = False
    if not healthy:
        raise state.StateError("candidate health verification failed")
    with state.locked_directory(directory) as fd:
        current = journal.read(fd)
        digest = _bound(current, approved, "health-check")
        if current["operation"] != operation or _time(clock) >= current["deadline"]:
            raise state.StateError("operation changed or deadline expired")
        return journal.advance_locked(fd, current, operation, digest, "committed", current["deadline"])
