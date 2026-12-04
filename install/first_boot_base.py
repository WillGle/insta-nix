#!/usr/bin/env python3
"""Recheck the expected booted base with the existing read-only doctor."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

import first_boot_state
import first_boot_step
import first_boot_version

DOCTOR = Path(__file__).resolve().parent.parent / "scripts" / "doctor.sh"
REQUIRED = frozenset({"storage-root", "storage-esp", "root-capacity", "system-paths", "systemd-system", "swap", "ssh"})
SYSTEM = re.compile(r"/nix/store/[a-z0-9]{32}-nixos-system-[^/\s]+\Z")


def verify(expected_system, transition_config=None, transition_sha256=None):
    if not isinstance(expected_system, str) or not SYSTEM.fullmatch(expected_system):
        raise first_boot_state.StateError("invalid expected base closure")
    if bool(transition_config) != bool(transition_sha256):
        raise first_boot_state.StateError("transition configuration and digest must be provided together")
    if not os.path.exists("/run/booted-system"):
        return False
    try:
        booted = os.path.realpath("/run/booted-system")
        if booted == expected_system:
            if os.path.realpath("/run/current-system") != expected_system:
                return False
        else:
            if not transition_config:
                return False
            import first_boot_transition
            if not first_boot_transition.verify(transition_config, transition_sha256, booted):
                return False
        result = subprocess.run(["bash", str(DOCTOR), "--json", "--profile", "laptop-base"],
                                check=False, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=120,
                                env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        if result.returncode != 0 or len(result.stdout) > 1024 * 1024:
            return False
        report = json.loads(result.stdout)
        checks = report.get("checks")
        if (report.get("schema") != 1 or report.get("profile") != "laptop-base"
                or report.get("status") != "pass" or not isinstance(checks, list)):
            return False
        names = {}
        for item in checks:
            if not isinstance(item, dict) or not isinstance(item.get("name"), str) or item["name"] in names:
                return False
            names[item["name"]] = item
        if any(name not in names or names[name].get("required") is not True or names[name].get("status") != "pass"
               for name in REQUIRED):
            return False
        return all(item.get("required") is not True or item.get("status") == "pass" for item in checks)
    except (OSError, subprocess.TimeoutExpired, ValueError, TypeError, AttributeError):
        return False


def input_digest(expected_system):
    if not isinstance(expected_system, str) or not SYSTEM.fullmatch(expected_system):
        raise first_boot_state.StateError("invalid expected base closure")
    return hashlib.sha256(("base-v1\0" + expected_system).encode() + DOCTOR.read_bytes()
                          + first_boot_version.code_digest("first_boot_base.py", "first_boot_transition.py",
                                                           "first_boot_deployment.py", "first_boot_state.py", "first_boot_step.py")
                          + (DOCTOR.parent / "verify-release.sh").read_bytes()).hexdigest()


def add_transition_arguments(parser):
    parser.add_argument("--transition-config")
    parser.add_argument("--transition-sha256")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Verify an explicitly selected booted base closure")
    parser.add_argument("--state-dir", required=True, help="existing private state directory")
    parser.add_argument("--expected-system", required=True, help="approved base closure store path")
    add_transition_arguments(parser)
    args = parser.parse_args(argv)
    if not SYSTEM.fullmatch(args.expected_system):
        parser.error("invalid expected base closure")
    try:
        digest = input_digest(args.expected_system)
        def reject_unverified():
            raise first_boot_state.StateError("base health or booted closure is not verified")
        result = first_boot_step.run_step(args.state_dir, "base", digest,
                                          apply=reject_unverified,
                                          verify=lambda: verify(args.expected_system, args.transition_config, args.transition_sha256))
        print(json.dumps({"schema": 1, "task": "base", "result": result}))
        return 0
    except (OSError, first_boot_state.StateError) as exc:
        print("first-boot base: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
