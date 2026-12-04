#!/usr/bin/env python3
"""Report recorded first-boot state without creating or modifying files."""

import argparse
import json
import sys

import first_boot_state as state


def main(argv=None):
    parser = argparse.ArgumentParser(description="Read recorded first-boot task status")
    parser.add_argument("--state-dir", default="/var/lib/insta-nix-first-boot")
    args = parser.parse_args(argv)
    try:
        result = state.status(args.state_dir)
    except FileNotFoundError:
        result = {"schema": 1, "liveVerification": "not-run", "state": "not-initialized",
                  "tasks": {name: {"status": "pending"} for name in state.TASKS}}
    except (OSError, state.StateError) as exc:
        print("first-boot status: " + str(exc), file=sys.stderr)
        return 1
    # Applicability varies by application; the journal does not attest to
    # interactive authentication or service-level restore checks.
    result["ownerActions"] = {
        "status": "review-required",
        "items": [
            {"action": "application-login", "status": "unknown-if-required"},
            {"action": "oauth-authorization", "status": "unknown-if-required"},
            {"action": "multi-factor-authentication", "status": "unknown-if-required"},
            {"action": "application-restore-verification", "status": "unknown-if-required"},
        ],
    }
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
