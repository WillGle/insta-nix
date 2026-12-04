#!/usr/bin/env python3
"""Experimental systemd activation worker; no CLI entry point yet."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time

import deployment_activation as activation
import deployment_contract as contract
import deployment_health as health
import deployment_rollback as rollback
import deployment_watchdog_runner as runner
import first_boot_state as state
import first_boot_vault as vault

UNIT = "insta-nix-deployment-activation.service"
TIMER = "insta-nix-deployment-watchdog.timer"
ENV = {"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"}


def in_activation_unit():
    try:
        lines = Path("/proc/self/cgroup").read_text(encoding="ascii").splitlines()
        return any(line.partition("::")[2].endswith("/" + UNIT) for line in lines if "::" in line)
    except (OSError, UnicodeError):
        return False


def watchdog_ready(system):
    """Require a running watchdog and enabled timer in the candidate closure."""
    try:
        unit_root = Path(system) / "etc/systemd/system"
        for name in (UNIT, "insta-nix-deployment-watchdog.service", TIMER,
                     "timers.target.wants/" + TIMER):
            target = (unit_root / name).resolve(strict=True)
            if not str(target).startswith("/nix/store/") or not target.is_file():
                return False
        result = subprocess.run(["systemctl", "is-active", "--quiet", TIMER], stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                timeout=15, check=False, env=ENV)
        return result.returncode == 0
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return False


def run(directory, *, clock):
    path = Path(directory)
    if not path.is_absolute() or path.resolve(strict=True) != path:
        raise state.StateError("deployment directory must be absolute without symlinks")
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(fd)
        if info.st_uid != os.geteuid() or info.st_mode & 0o7777 != 0o700:
            raise state.StateError("unsafe deployment directory")
        raw_contract = runner.private_file(fd, "contract.json")
        raw_inventory = runner.private_file(fd, "inventory.json")
        raw_host = runner.private_file(fd, "host-identity.json")
        approved = contract.validate(json.loads(raw_contract, object_pairs_hook=state._pairs))
        inventory = json.loads(raw_inventory, object_pairs_hook=state._pairs)
        identity = json.loads(raw_host, object_pairs_hook=state._pairs)
        if (hashlib.sha256(raw_inventory).hexdigest() != approved["inventorySha256"]
                or hashlib.sha256(raw_host).hexdigest() != approved["hostIdentitySha256"]
                or not isinstance(identity, dict) or not isinstance(inventory, dict)
                or inventory.get("identity") != identity):
            raise state.StateError("deployment identity mismatch")
        disk, serial = identity.get("osWholeDiskById"), identity.get("osSerial")
        if not isinstance(disk, str) or not isinstance(serial, str):
            raise state.StateError("deployment disk identity missing")
        def revalidate():
            return (os.path.realpath("/run/current-system") == approved["knownGood"]
                    and vault.verify(str(path / "inventory.json"), approved["inventorySha256"], disk, serial)
                    and rollback.checks.gc_root_protects(approved["knownGood"], runner.GC_ROOT)
                    and rollback.checks.boot_entry_present(approved["knownGood"])
                    and rollback.closure_valid(approved["knownGood"]) and rollback.closure_valid(approved["system"])
                    and watchdog_ready(approved["system"])
                    and runner.private_file(fd, "contract.json") == raw_contract
                    and runner.private_file(fd, "inventory.json") == raw_inventory
                    and runner.private_file(fd, "host-identity.json") == raw_host)
        activation.begin(str(path), approved, clock=clock, revalidate=revalidate)
        try:
            for command in (["nix-env", "--profile", rollback.PROFILE, "--set", approved["system"]],
                            [approved["system"] + "/bin/switch-to-configuration", "switch"]):
                result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                        stderr=subprocess.DEVNULL, timeout=300, check=False, env=ENV)
                if result.returncode:
                    raise state.StateError("candidate activation failed")
            def verify(system, policy):
                return (os.path.realpath(rollback.PROFILE) == system and watchdog_ready(system)
                        and health.assess(policy, system)["result"] == "PASS")
            return activation.complete(str(path), approved, clock=clock, verify=verify,
                                       remote_confirmed=lambda: False)["phase"]
        except Exception:
            try:
                activation.request_rollback(str(path), approved)
            except (OSError, ValueError, state.StateError):
                pass  # An already-running watchdog or its deadline remains authoritative.
            raise

    finally:
        os.close(fd)


def main():
    try:
        if os.geteuid() != 0 or not in_activation_unit():
            raise state.StateError("activation must run as root in its dedicated systemd unit")
        result = run(runner.DIRECTORY, clock=lambda: int(time.time()))
        print("deployment activation: " + result, file=sys.stderr)
        return 0
    except (OSError, ValueError, TypeError, state.StateError, subprocess.TimeoutExpired) as exc:
        print("deployment activation: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
