"""Orchestrate an approved deployment through the dedicated systemd unit."""
import json
import os
import sys
import subprocess
import time

import deployment_activation_worker as worker
import deployment_state as journal
import deployment_contract as contract
import deployment_plan as plan
import deployment_prepare as prepare
import deployment_watchdog_runner as runner
import first_boot_state as state


def apply(approved, evidence, inventory_bytes, host_bytes, approval, *, directory, now, start):
    """Run full preflight, arm the private journal and start a detached unit."""
    if approval != contract.digest(approved):
        raise state.StateError("exact contract approval is required")
    if evidence.get("gc_root") != runner.GC_ROOT:
        raise state.StateError("approved known-good GC root is required")
    if not callable(start):
        raise state.StateError("activation starter is required")
    def preflight():
        report = plan.inspect(approved, **evidence)
        # Publish the exact checked plan before writing a journal or starting
        # activation. If output cannot be delivered, fail closed.
        print(json.dumps(report, indent=2, sort_keys=True), file=sys.stdout, flush=True)
        return (report.get("contractSha256") == approval and bool(report.get("checks"))
                and all(value == "PASS" for value in report["checks"].values())
                and int(time.time()) < now + approved["watchdogSeconds"])
    armed = prepare.prepare(directory, approved, inventory_bytes, host_bytes, approval, now,
                            preflight=preflight, watchdog_ready=lambda: worker.watchdog_ready(approved["system"]),
                            clock=lambda: int(time.time()))
    if start() is not True:
        raise state.StateError("activation did not start; watchdog remains armed")
    return {"schema": 1, "operation": armed["operation"], "phase": "armed",
            "deadline": armed["deadline"], "activation": "started-asynchronously"}


def start_unit():
    try:
        result = subprocess.run(["systemctl", "start", "--no-block", worker.UNIT], stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30, check=False,
                                env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        return result.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def live(approved, evidence, inventory_bytes, host_bytes, approval):
    if os.geteuid() != 0:
        raise state.StateError("deployment apply requires root")
    return apply(approved, evidence, inventory_bytes, host_bytes, approval,
                 directory=runner.DIRECTORY, now=int(time.time()), start=start_unit)


def request_rollback(directory, approved, approval, *, start):
    """Request the preauthorized known-good rollback under the journal lock."""
    digest = contract.digest(approved)
    if approval != digest or not callable(start):
        raise state.StateError("exact contract approval is required")
    with state.locked_directory(directory) as fd:
        current = journal.read(fd)
        if current is None or current["contractSha256"] != digest:
            raise state.StateError("rollback contract does not match journal")
        if current["phase"] in ("armed", "activating", "health-check", "committed", "rollback-failed"):
            current = journal.advance_locked(fd, current, current["operation"], digest,
                                             "rolling-back", current["deadline"])
        elif current["phase"] != "rolling-back":
            raise state.StateError("deployment is not eligible for rollback")
    if start() is not True:
        raise state.StateError("watchdog start failed; rollback request remains durable")
    return {"schema": 1, "operation": current["operation"], "phase": "rolling-back"}


def start_watchdog():
    try:
        result = subprocess.run(["systemctl", "start", "--no-block", "insta-nix-deployment-watchdog.service"],
                                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                timeout=30, check=False, env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        return result.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False
