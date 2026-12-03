#!/usr/bin/env python3
"""Read and validate one D04 journal without creating state or taking a lock."""
import json
import sys

import orchestration_state as journal


def main(argv):
    if len(argv) != 1:
        print("error: status requires a journal path", file=sys.stderr)
        return 2
    try:
        state = journal.read_status(argv[0])
    except (journal.JournalError, OSError) as exc:
        print("error: invalid journal: " + str(exc), file=sys.stderr)
        return 1
    print(json.dumps({key: state[key] for key in ("schema", "operationId", "phase", "result", "updatedAt")}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
