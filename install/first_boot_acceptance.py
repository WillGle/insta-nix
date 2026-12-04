"""Journal final first-boot acceptance from live, task-specific checks.

This module provides no default passing checks and performs no activation.
Its caller must supply independently verified checks for all prerequisites and
an actual acceptance check, including any required owner actions.
"""

import hashlib
import json

import first_boot_state as state
import first_boot_step as step
import first_boot_version


def run(*, state_dir, prerequisites, acceptance_digest, verify_acceptance):
    """Record acceptance only while every required live check succeeds."""
    required = set(state.DEPENDENCIES["acceptance"])
    if not isinstance(prerequisites, dict) or set(prerequisites) != required:
        raise state.StateError("all acceptance prerequisites are required")
    if not isinstance(acceptance_digest, str) or not state.DIGEST.fullmatch(acceptance_digest):
        raise state.StateError("an explicit acceptance contract digest is required")
    if not callable(verify_acceptance):
        raise state.StateError("a live acceptance check is required")
    for value in prerequisites.values():
        if (not isinstance(value, tuple) or len(value) != 2 or not isinstance(value[0], str)
                or not state.DIGEST.fullmatch(value[0]) or not callable(value[1])):
            raise state.StateError("invalid acceptance prerequisite")
    binding = {name: prerequisites[name][0] for name in sorted(required)}
    binding["acceptanceContract"] = acceptance_digest
    digest = hashlib.sha256(b"first-boot-acceptance-v1\0"
                            + json.dumps(binding, sort_keys=True, separators=(",", ":")).encode()
                            + first_boot_version.code_digest("first_boot_acceptance.py", "first_boot_state.py",
                                                             "first_boot_step.py")).hexdigest()

    def verify_all():
        return all(check() for _, check in prerequisites.values()) and bool(verify_acceptance())

    def reject_incomplete():
        raise state.StateError("acceptance checks are incomplete")

    return step.run_step(state_dir, "acceptance", digest, apply=reject_incomplete,
                         verify=verify_all, prerequisites=prerequisites)
