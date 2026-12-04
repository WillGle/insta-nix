#!/usr/bin/env python3
"""Timer entry point for an already-authorized deployment journal.

The experimental controller provisions this state. The runner is disabled by
default and must pass the remaining acceptance gates before real-world use.
"""
import datetime
import hashlib
import json
import os
from pathlib import Path
import stat
import sys
import time

import deployment_contract as contract
import deployment_rollback as rollback
import deployment_quiesce as quiesce
import deployment_state as journal
import deployment_watchdog as watchdog
import first_boot_state as state
import first_boot_vault as vault

DIRECTORY = "/var/lib/insta-nix/deployment"
GC_ROOT = "/nix/var/nix/gcroots/insta-nix/known-good"


def private_file(directory_fd, name):
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory_fd)
    try:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1 or info.st_size > 1048576):
            raise state.StateError("unsafe deployment evidence")
        with os.fdopen(fd, "rb") as stream:
            fd = None
            raw = stream.read(1048577)
        if len(raw) > 1048576:
            raise state.StateError("deployment evidence too large")
        return raw
    finally:
        if fd is not None:
            os.close(fd)


def run(directory, now):
    """Load private evidence and execute only the matching journal operation."""
    path = Path(directory)
    if not path.is_absolute() or path.resolve(strict=True) != path:
        raise state.StateError("deployment directory must be absolute without symlinks")
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(fd)
        if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise state.StateError("unsafe deployment directory")
        raw_contract = private_file(fd, "contract.json")
        raw_inventory = private_file(fd, "inventory.json")
        raw_identity = private_file(fd, "host-identity.json")
        approved = contract.validate(json.loads(raw_contract, object_pairs_hook=state._pairs))
        inventory = json.loads(raw_inventory, object_pairs_hook=state._pairs)
        identity = json.loads(raw_identity, object_pairs_hook=state._pairs)
        if (hashlib.sha256(raw_inventory).hexdigest() != approved["inventorySha256"]
                or hashlib.sha256(raw_identity).hexdigest() != approved["hostIdentitySha256"]
                or not isinstance(inventory, dict) or inventory.get("identity") != identity
                or not isinstance(identity, dict)):
            raise state.StateError("deployment identity evidence mismatch")
        disk, serial = identity.get("osWholeDiskById"), identity.get("osSerial")
        if not isinstance(disk, str) or not isinstance(serial, str):
            raise state.StateError("deployment disk identity missing")
        def do_rollback(target):
            if not vault.verify(str(path / "inventory.json"), approved["inventorySha256"], disk, serial):
                return False
            if (private_file(fd, "contract.json") != raw_contract or private_file(fd, "inventory.json") != raw_inventory
                    or private_file(fd, "host-identity.json") != raw_identity):
                return False
            if not quiesce.quiesce():
                return False
            return rollback.rollback(target, GC_ROOT)
        def report(phase, operation):
            print("deployment watchdog: " + phase + " operation=" + operation, file=sys.stderr, flush=True)
        # A wall clock that moved behind the last journal write cannot safely
        # extend a previously armed rollback deadline indefinitely.
        record = journal.status(str(path))["state"]
        if not isinstance(record, dict):
            raise state.StateError("deployment journal missing")
        updated = int(datetime.datetime.strptime(record["updatedAt"], "%Y-%m-%dT%H:%M:%SZ")
                      .replace(tzinfo=datetime.timezone.utc).timestamp())
        effective_now = max(now, record["deadline"]) if now < updated else now
        return watchdog.enforce(str(path), approved, effective_now, rollback=do_rollback,
                                verify=rollback.verify, alert=report)
    finally:
        os.close(fd)


def main():
    try:
        if os.geteuid() != 0:
            raise state.StateError("watchdog requires root")
        if not os.path.exists(DIRECTORY):
            return 0
        outcome = run(DIRECTORY, int(time.time()))
        print("deployment watchdog: " + outcome, file=sys.stderr)
        return 1 if outcome == "rollback-failed" else 0
    except (OSError, ValueError, TypeError, state.StateError) as exc:
        print("deployment watchdog: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
