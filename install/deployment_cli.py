#!/usr/bin/env python3
"""Experimental deployment planning and explicitly approved apply."""
import argparse
import json
import os
import time
from pathlib import Path
import sys

import deployment_activation as activation
import deployment_activation_worker as worker
import deployment_controller as controller
import deployment_health as health
import deployment_rollback as rollback
import deployment_plan as plan
import deployment_watchdog_runner as runner
import deployment_state as state
import first_boot_state


def main(argv=None):
    parser = argparse.ArgumentParser(description="Inspect a proposed controlled deployment")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--plan", action="store_true")
    mode.add_argument("--apply", action="store_true")
    mode.add_argument("--rollback", action="store_true")
    mode.add_argument("--status", action="store_true")
    mode.add_argument("--confirm", action="store_true")
    for option in ("contract", "bundle", "trust-anchor", "identity", "profile", "inventory",
                   "backup-status", "recovery-plan", "host-identity", "gc-root"):
        parser.add_argument("--" + option)
    parser.add_argument("--state-dir")
    parser.add_argument("--approval", help="owner-approved contract digest")
    parser.add_argument("--operation", help="operation ID observed after reconnect")
    args = parser.parse_args(argv)
    if args.status:
        if args.state_dir is None:
            parser.error("--status requires --state-dir")
        try:
            print(json.dumps(state.status(args.state_dir), indent=2, sort_keys=True))
            return 0
        except (OSError, ValueError, first_boot_state.StateError) as exc:
            print("deployment status: " + str(exc), file=sys.stderr)
            return 1
    if args.apply or args.rollback or args.confirm:
        if not str(Path(__file__).resolve()).startswith("/nix/store/"):
            print("deployment: operation requires the immutable packaged controller", file=sys.stderr)
            return 2
        if args.approval is None or args.state_dir != runner.DIRECTORY:
            parser.error("operation requires --approval and the configured state directory")
        if args.apply and args.gc_root != runner.GC_ROOT:
            parser.error("--apply requires the configured GC root")
    if args.confirm:
        if args.contract is None or args.operation is None:
            parser.error("--confirm requires --contract and --operation")
        try:
            if os.geteuid() != 0 or not os.environ.get("SSH_CONNECTION"):
                raise first_boot_state.StateError("confirmation requires SSH_CONNECTION; verify the SSH session independently")
            value, _ = plan.read_json(args.contract)
            if controller.contract.digest(value) != args.approval:
                raise first_boot_state.StateError("contract approval mismatch")
            def verify(system, policy):
                return (os.path.realpath(rollback.PROFILE) == system and worker.watchdog_ready(system)
                        and health.assess(policy, system)["result"] == "PASS")
            result = activation.confirm(runner.DIRECTORY, value, args.operation,
                                        clock=lambda: int(time.time()), verify=verify)
            print(json.dumps(result, indent=2, sort_keys=True))
            return 0
        except (OSError, ValueError, TypeError, KeyError) as exc:
            print("deployment confirmation: " + str(exc), file=sys.stderr)
            return 1
    if args.rollback:
        if args.contract is None:
            parser.error("--rollback requires --contract")
        try:
            if os.geteuid() != 0:
                raise first_boot_state.StateError("rollback requires root")
            value, _ = plan.read_json(args.contract)
            print(json.dumps(controller.request_rollback(runner.DIRECTORY, value, args.approval,
                                                        start=controller.start_watchdog), indent=2, sort_keys=True))
            return 0
        except (OSError, ValueError, TypeError, KeyError) as exc:
            print("deployment rollback: " + str(exc), file=sys.stderr)
            return 1
    if any(getattr(args, name) is None for name in ("contract", "bundle", "trust_anchor", "identity", "profile",
                                                    "inventory", "backup_status", "recovery_plan", "host_identity", "gc_root")):
        parser.error("--plan requires all evidence paths and identity")
    try:
        value, _ = plan.read_json(args.contract)
        evidence = dict(bundle=args.bundle, trust_anchor=args.trust_anchor, identity=args.identity,
                        profile=args.profile, inventory=args.inventory, backup_status=args.backup_status,
                        recovery_plan=args.recovery_plan, host_identity=args.host_identity, gc_root=args.gc_root)
        if args.apply:
            _, inventory_bytes = plan.read_json(args.inventory)
            _, host_bytes = plan.read_json(args.host_identity)
            result = controller.live(value, evidence, inventory_bytes, host_bytes, args.approval)
            print(json.dumps(result, indent=2, sort_keys=True))
            return 0
        result = plan.inspect(value, **evidence)
        print(json.dumps(result, indent=2, sort_keys=True))
        return 0 if all(status == "PASS" for status in result["checks"].values()) else 1
    except (OSError, ValueError, TypeError, KeyError) as exc:
        print("deployment plan: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
