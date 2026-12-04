"""Bounded known-good rollback callbacks for the experimental watchdog.

Not an entry point: callers must first authenticate the operation and bind this
callback to the journal's approved contract. No database or user data rollback
is performed.
"""
import os
import subprocess

import deployment_checks as checks
import deployment_contract as contract
import deployment_health as health

ENV = {"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"}
PROFILE = "/nix/var/nix/profiles/system"


def closure_valid(system):
    if not isinstance(system, str) or not contract.SYSTEM.fullmatch(system):
        return False
    try:
        result = subprocess.run(["nix-store", "--query", "--requisites", system], stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=120, check=False, env=ENV)
        if result.returncode or len(result.stdout) > 16 * 1024 * 1024:
            return False
        paths = result.stdout.decode("utf-8").splitlines()
        if system not in paths or not paths or any(not path.startswith("/nix/store/") or "\x00" in path for path in paths):
            return False
        for offset in range(0, len(paths), 100):
            verified = subprocess.run(["nix-store", "--verify-path", *paths[offset:offset + 100]],
                                      stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                      timeout=300, check=False, env=ENV)
            if verified.returncode:
                return False
        return True
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        return False


def rollback(system, gc_root):
    """Switch only an already-protected, intact known-good system."""
    if os.geteuid() != 0 or not isinstance(system, str) or not contract.SYSTEM.fullmatch(system):
        return False
    try:
        if not checks.gc_root_protects(system, gc_root) or not closure_valid(system):
            return False
        if not checks.boot_entry_present(system):
            return False
        commands = (["nix-env", "--profile", PROFILE, "--set", system],
                    [system + "/bin/switch-to-configuration", "switch"])
        for command in commands:
            result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL, timeout=300, check=False, env=ENV)
            if result.returncode:
                return False
        return True
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return False


def verify(system, policy):
    """Require the profile, active closure and critical health to agree."""
    return os.path.realpath(PROFILE) == system and health.assess(policy, system)["result"] == "PASS"
