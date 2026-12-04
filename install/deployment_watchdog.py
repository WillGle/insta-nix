"""Pure watchdog decisions for a future systemd-controlled deployment."""
import deployment_contract as contract
import deployment_state as journal
import first_boot_state as state


def decision(record, now):
    """Return a bounded action; never activate or roll back directly."""
    if not isinstance(record, dict) or type(now) is not int or now < 0:
        raise state.StateError("invalid watchdog input")
    phase = record.get("phase")
    deadline = record.get("deadline")
    if phase not in journal.PHASES or type(deadline) is not int or deadline <= 0:
        raise state.StateError("invalid watchdog state")
    if phase in ("committed", "rolled-back"):
        return "complete"
    if phase == "prepared":
        return "not-armed"
    if phase in ("rolling-back", "rollback-failed"):
        return "resume-rollback"
    return "rollback" if now >= deadline else "wait"


def enforce(path, approved_contract, now, *, rollback, verify, alert):
    """Enforce an expired journal through bounded, injected operations.

    The caller owns real command execution, timeout enforcement, durable
    scheduling, approval and independent known-good verification. The journal
    lock is held during rollback and verification so another controller cannot
    race this attempt. An interrupted attempt resumes only for the same digest.
    """
    digest = contract.digest(approved_contract)
    if not all(callable(callback) for callback in (rollback, verify, alert)):
        raise state.StateError("watchdog callbacks required")
    with state.locked_directory(path) as directory_fd:
        current = journal.read(directory_fd)
        if current is None or current["contractSha256"] != digest:
            raise state.StateError("watchdog contract does not match journal")
        action = decision(current, now)
        if action not in ("rollback", "resume-rollback"):
            return action
        operation, deadline = current["operation"], current["deadline"]
        if current["phase"] != "rolling-back":
            current = journal.advance_locked(directory_fd, current, operation, digest, "rolling-back", deadline)
        known_good = approved_contract["knownGood"]
        try:
            ok = rollback(known_good) is True and verify(known_good, approved_contract["healthPolicy"]) is True
        except Exception:
            ok = False
        phase = "rolled-back" if ok else "rollback-failed"
        journal.advance_locked(directory_fd, current, operation, digest, phase, deadline)
        try:
            alert(phase, operation)
        except Exception:
            # Failure is visible through the durable phase, even if alerting fails.
            pass
        return phase
