#!/usr/bin/env python3
"""Check approved boot and Vault identity without mounting or changing disks."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

import first_boot_base as base
import first_boot_state as state
import first_boot_step as step
import first_boot_version

INVENTORY = Path(__file__).resolve().parent / "inventory.sh"
BY_ID = re.compile(r"/dev/disk/by-id/[A-Za-z0-9._:+-]+\Z")


def read_inventory(path, digest):
    if not state.DIGEST.fullmatch(digest):
        raise state.StateError("invalid inventory digest")
    candidate = Path(path)
    if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
        raise state.StateError("inventory must be absolute without symlinks")
    fd = os.open(candidate, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > 1024 * 1024:
            raise state.StateError("inventory is not a bounded regular file")
        with os.fdopen(fd, "rb") as handle:
            fd = None
            content = handle.read(1024 * 1024 + 1)
    finally:
        if fd is not None:
            os.close(fd)
    if len(content) > 1024 * 1024 or hashlib.sha256(content).hexdigest() != digest:
        raise state.StateError("inventory digest mismatch")
    return content


def verify(path, digest, disk, serial):
    if (not BY_ID.fullmatch(disk) or not serial or len(serial) > 256
            or any(ord(char) < 32 or ord(char) == 127 for char in serial)):
        raise state.StateError("invalid disk identity")
    try:
        content = read_inventory(path, digest)
        result = subprocess.run(["bash", str(INVENTORY), "check-booted-disk", disk, serial, path],
                                check=False, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, timeout=120,
                                env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        return result.returncode == 0 and read_inventory(path, digest) == content
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return False


def input_digest(inventory_sha256, disk_by_id, disk_serial):
    if (not state.DIGEST.fullmatch(inventory_sha256) or not BY_ID.fullmatch(disk_by_id)
            or not disk_serial or len(disk_serial) > 256
            or any(ord(char) < 32 or ord(char) == 127 for char in disk_serial)):
        raise state.StateError("invalid approved disk identity")
    identity = ("vault-v1\0" + inventory_sha256 + "\0" + disk_by_id + "\0" + disk_serial).encode()
    return hashlib.sha256(identity + INVENTORY.read_bytes()
                          + first_boot_version.code_digest("first_boot_vault.py", "first_boot_state.py", "first_boot_step.py")).hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Verify the approved Vault and boot disk")
    parser.add_argument("--state-dir", required=True)
    parser.add_argument("--expected-system", required=True)
    base.add_transition_arguments(parser)
    parser.add_argument("--inventory", required=True)
    parser.add_argument("--inventory-sha256", required=True)
    parser.add_argument("--disk-by-id", required=True)
    parser.add_argument("--disk-serial", required=True)
    args = parser.parse_args(argv)
    try:
        read_inventory(args.inventory, args.inventory_sha256)
        digest = input_digest(args.inventory_sha256, args.disk_by_id, args.disk_serial)
        def reject_unverified():
            raise state.StateError("approved Vault or boot disk identity is not verified")
        result = step.run_step(args.state_dir, "vault", digest, apply=reject_unverified,
                               verify=lambda: verify(args.inventory, args.inventory_sha256,
                                                     args.disk_by_id, args.disk_serial),
                               prerequisites={"base": (base.input_digest(args.expected_system),
                                                        lambda: base.verify(args.expected_system, args.transition_config,
                                                                            args.transition_sha256))})
        print(json.dumps({"schema": 1, "task": "vault", "result": result}))
        return 0
    except (OSError, ValueError, state.StateError) as exc:
        print("first-boot vault: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
