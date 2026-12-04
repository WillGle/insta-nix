"""Read-only verification of an explicitly approved signed deployment.

This does not import a closure, activate a generation, or record completion.
The release verifier remains responsible for validating the signed bundle.
"""

import hashlib
import argparse
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

import first_boot_base as base
import first_boot_secrets as secrets
import first_boot_state as state
import first_boot_step as step
import first_boot_vault as vault
import first_boot_version

VERIFY_RELEASE = Path(__file__).resolve().parent.parent / "scripts" / "verify-release.sh"


def _bounded_file(path, limit):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > limit:
            raise state.StateError("release evidence is not a bounded regular file")
        with os.fdopen(fd, "rb") as handle:
            fd = None
            data = handle.read(limit + 1)
        if len(data) > limit:
            raise state.StateError("release evidence is too large")
        return data
    finally:
        if fd is not None:
            os.close(fd)


def _system_paths_match(system):
    return (os.path.realpath("/run/booted-system") == system
            and os.path.realpath("/run/current-system") == system)


def input_digest(release):
    binding = json.dumps(release, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(b"deployment-v1\0" + binding
                          + first_boot_version.code_digest("first_boot_deployment.py", "first_boot_state.py",
                                                           "first_boot_step.py")
                          + VERIFY_RELEASE.read_bytes()).hexdigest()


def verify(*, bundle, manifest_digest, trust_anchor, trust_anchor_digest,
           identity, revision, tag, profile, expected_inventory_digest, expected_system=None, require_running=True):
    """Verify a signed release and require its system to be booted and active."""
    if (not all(isinstance(value, str) and state.DIGEST.fullmatch(value)
                for value in (manifest_digest, trust_anchor_digest, expected_inventory_digest))
            or not isinstance(revision, str) or not re.fullmatch(r"[0-9a-f]{40}", revision)
            or not isinstance(tag, str) or not tag or not isinstance(identity, str) or not identity
            or profile not in ("laptop", "laptop-base")
            or not isinstance(bundle, str) or not isinstance(trust_anchor, str)):
        raise state.StateError("invalid approved deployment identity")
    candidate = Path(bundle)
    if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
        raise state.StateError("release directory must be absolute without symlinks")
    command = ["bash", str(VERIFY_RELEASE), "--bundle", str(candidate), "--schema", "1", "--signed",
               "--manifest-digest", manifest_digest, "--trust-anchor", trust_anchor,
               "--trust-anchor-sha256", trust_anchor_digest, "--identity", identity,
               "--expected-sha", revision, "--expected-tag", tag, "--expected-profile", profile,
               "--expected-architecture", "x86_64-linux"]
    try:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, timeout=1800, check=False,
                                env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        if result.returncode:
            return False
        checksums = _bounded_file(candidate / "SHA256SUMS", 1024 * 1024)
        if hashlib.sha256(checksums).hexdigest() != manifest_digest:
            return False
        inventory = _bounded_file(candidate / "inventory.json", 1024 * 1024)
        if hashlib.sha256(inventory).hexdigest() != expected_inventory_digest:
            return False
        inventory_entries = [line for line in checksums.splitlines() if line.endswith(b"  inventory.json")]
        if (len(inventory_entries) != 1
                or inventory_entries[0] != expected_inventory_digest.encode() + b"  inventory.json"):
            return False
        entries = [line for line in checksums.splitlines() if line.endswith(b"  release")]
        release = _bounded_file(candidate / "release", 65536)
        if len(entries) != 1 or entries[0] != hashlib.sha256(release).hexdigest().encode() + b"  release":
            return False
        lines = release.decode("utf-8").splitlines()
        if (len(lines) != 6 or lines[0] != revision or lines[1] != profile
                or not base.SYSTEM.fullmatch(lines[2])
                or (expected_system is not None and lines[2] != expected_system)):
            return False
        return not require_running or _system_paths_match(lines[2])
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        return False


def main(argv=None):
    parser = argparse.ArgumentParser(description="Record a verified, already booted signed release; never deploys")
    for name in ("state-dir", "expected-base", "approved-system", "bundle", "manifest-digest",
                 "trust-anchor", "trust-anchor-digest", "identity", "revision", "tag", "profile",
                 "secret-manifest", "secret-checker", "inventory", "inventory-sha256", "disk-by-id", "disk-serial"):
        parser.add_argument("--" + name, required=True)
    args = parser.parse_args(argv)
    try:
        if not base.SYSTEM.fullmatch(args.approved_system):
            raise state.StateError("invalid approved system")
        manifest = secrets.manifest_bytes(args.secret_manifest)
        vault.read_inventory(args.inventory, args.inventory_sha256)
        release = {"bundle": args.bundle, "manifest_digest": args.manifest_digest,
                   "trust_anchor": args.trust_anchor, "trust_anchor_digest": args.trust_anchor_digest,
                   "identity": args.identity, "revision": args.revision, "tag": args.tag,
                   "profile": args.profile, "expected_system": args.approved_system,
                   "expected_inventory_digest": args.inventory_sha256}
        digest = input_digest(release)
        def current_release():
            # The pinned inventory must remain identical throughout release
            # verification, rather than merely naming the same path.
            vault.read_inventory(args.inventory, args.inventory_sha256)
            valid = verify(**release)
            vault.read_inventory(args.inventory, args.inventory_sha256)
            return valid
        def approved_base():
            # An approved signed transition must be present before treating
            # the new booted system as a continuation of the original base.
            return base.verify(args.expected_base) or (current_release() and base.verify(args.approved_system))
        def reject_unverified():
            raise state.StateError("approved release is not booted and active")
        result = step.run_step(
            args.state_dir, "deployment", digest, apply=reject_unverified, verify=current_release,
            prerequisites={
                "base": (base.input_digest(args.expected_base), approved_base),
                "secrets": (secrets.input_digest(args.secret_checker, manifest),
                            lambda: secrets.verify(args.secret_checker, args.secret_manifest, manifest)),
                "vault": (vault.input_digest(args.inventory_sha256, args.disk_by_id, args.disk_serial),
                          lambda: vault.verify(args.inventory, args.inventory_sha256, args.disk_by_id, args.disk_serial)),
            })
        print(json.dumps({"schema": 1, "task": "deployment", "result": result, "activation": "not-performed"}))
        return 0
    except (OSError, ValueError, TypeError, state.StateError) as exc:
        print("first-boot deployment: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
