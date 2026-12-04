"""Run one approved first-boot step with durable, verified completion.

Callers supply fixed, task-specific operations and verification; this module
does not parse commands, grant approvals, or implement any production action.
"""

import first_boot_state as journal


def run_step(directory, task, digest, *, apply, verify, prerequisites=None):
    """Revalidate, execute if needed, and mark complete only after verification.

    Both callbacks run while holding the exclusive state lock. A false verify
    result means the desired state is not yet demonstrated. Exceptions propagate
    after a best-effort failure record, preserving the original error.
    """
    with journal.locked_directory(directory) as fd:
        current = journal.read(fd)
        if task not in journal.DEPENDENCIES:
            raise journal.StateError("unknown first-boot task")
        prerequisites = {} if prerequisites is None else prerequisites
        if not isinstance(prerequisites, dict) or set(prerequisites) != set(journal.DEPENDENCIES[task]):
            raise journal.StateError("task prerequisites are incomplete")
        for name, (expected_digest, check) in prerequisites.items():
            record = current["tasks"].get(name)
            matches = bool(record and record["status"] == "complete" and record["inputDigest"] == expected_digest)
            if not matches:
                # A different requested input says nothing about the validity
                # of the recorded prerequisite. Only the dependent evidence
                # is stale for this invocation.
                if current["tasks"].get(task, {}).get("status") == "complete":
                    old = current["tasks"][task]
                    journal.invalidate(fd, current, task, old["inputDigest"])
                raise journal.StateError("task prerequisite is not verified: " + name)
            try:
                valid = bool(check())
            except Exception:
                if record and record["status"] == "complete":
                    journal.invalidate(fd, current, name, record["inputDigest"])
                raise
            if not valid:
                # Invalidate stale prerequisite evidence and all downstream
                # completion records before refusing the dependent step.
                if record and record["status"] == "complete":
                    journal.invalidate(fd, current, name, record["inputDigest"])
                elif current["tasks"].get(task, {}).get("status") == "complete":
                    old = current["tasks"][task]
                    journal.invalidate(fd, current, task, old["inputDigest"])
                raise journal.StateError("task prerequisite is not verified: " + name)
        prior = current["tasks"].get(task)
        if prior and prior["status"] == "complete" and prior["inputDigest"] == digest:
            try:
                still_valid = verify()
            except Exception:
                journal.invalidate(fd, current, task, digest)
                raise
            if still_valid:
                return "already-complete"
            # The previous completion is no longer evidence of live state.
            current = journal.invalidate(fd, current, task, digest)
        current = journal.update(fd, current, task, digest, "started")
        try:
            if not verify():
                apply()
            if not verify():
                raise journal.StateError("task postcondition is not verified")
            journal.update(fd, current, task, digest, "complete")
            return "complete"
        except Exception:
            try:
                journal.update(fd, current, task, digest, "failed")
            except (OSError, journal.StateError):
                pass
            raise
