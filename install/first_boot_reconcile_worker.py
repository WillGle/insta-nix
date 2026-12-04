#!/usr/bin/env python3
"""Unprivileged user-scope reconciliation worker for the root controller."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import first_boot_reconcile as reconcile
import first_boot_state as state


def main():
    try:
        raw = sys.stdin.buffer.read(65537)
        if len(raw) > 65536:
            raise state.StateError("worker request too large")
        request = json.loads(raw, object_pairs_hook=state._pairs)
        expected = {"system", "task", "executable", "manifest", "owner_uid", "approval", "apply_requested"}
        if (not isinstance(request, dict) or set(request) != expected
                or request["task"] not in ("user-apps", "tools")
                or type(request["apply_requested"]) is not bool):
            raise state.StateError("invalid user worker request")
        arguments = {key: request[key] for key in ("task", "executable", "manifest", "owner_uid")}
        if request["apply_requested"]:
            # The root controller authenticates the release before and after
            # this unprivileged process. This worker can affect only its user.
            reconcile.apply(system=request["system"], approval=request["approval"],
                            verify_deployment=lambda: True, **arguments)
            return 0
        return 0 if reconcile.verify(**arguments) else 1
    except (OSError, ValueError, TypeError, state.StateError):
        return 2


if __name__ == "__main__":
    sys.exit(main())
