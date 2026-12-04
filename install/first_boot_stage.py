#!/usr/bin/env python3
"""Explicit, resumable staging of a selected snapshot; never a live restore."""

import argparse
import json
import os
import sys

import first_boot_base as base
import first_boot_restore as restore
import first_boot_restore_stage as staging
import first_boot_secrets as secrets
import first_boot_stage_workflow as workflow
import first_boot_state as state
import first_boot_vault as vault


def main(argv=None):
    parser = argparse.ArgumentParser(description="Plan or explicitly stage a selected backup snapshot")
    parser.add_argument("--apply", action="store_true", help="perform staged restore after checking prerequisites")
    parser.add_argument("--confirm-snapshot", help="repeat the exact full snapshot ID to authorize staging")
    parser.add_argument("--state-dir", required=True)
    parser.add_argument("--expected-system", required=True)
    base.add_transition_arguments(parser)
    parser.add_argument("--secret-manifest", required=True)
    parser.add_argument("--secret-checker", required=True)
    parser.add_argument("--inventory", required=True)
    parser.add_argument("--inventory-sha256", required=True)
    parser.add_argument("--disk-by-id", required=True)
    parser.add_argument("--disk-serial", required=True)
    parser.add_argument("--data-tool", required=True)
    parser.add_argument("--snapshot", required=True)
    parser.add_argument("--destination", required=True)
    args = parser.parse_args(argv)
    if not staging.SNAPSHOT.fullmatch(args.snapshot):
        parser.error("snapshot must be a full lowercase ID")
    if args.confirm_snapshot is not None and not args.apply:
        parser.error("snapshot confirmation requires --apply")
    if not args.apply:
        print(json.dumps({"schema": 1, "mode": "plan", "snapshot": args.snapshot,
                          "destination": args.destination, "verification": "not-run", "approval": "not-granted"}))
        return 0
    if args.confirm_snapshot != args.snapshot:
        parser.error("--apply requires --confirm-snapshot with the exact full ID")
    try:
        manifest = secrets.manifest_bytes(args.secret_manifest)
        secret_digest = secrets.input_digest(args.secret_checker, manifest)
        vault.read_inventory(args.inventory, args.inventory_sha256)
        vault_digest = vault.input_digest(args.inventory_sha256, args.disk_by_id, args.disk_serial)
        base.input_digest(args.expected_system)
        # Both checks independently revalidate the selected base. The journal
        # binds the direct secrets/Vault prerequisites and their input digests.
        def base_ok():
            return base.verify(args.expected_system, args.transition_config, args.transition_sha256)
        result = workflow.run(
            state_dir=args.state_dir, data_tool=args.data_tool, snapshot=args.snapshot,
            destination=args.destination, environment=dict(os.environ),
            prerequisites={
                "secrets": (secret_digest, lambda: base_ok() and secrets.verify(args.secret_checker, args.secret_manifest, manifest)),
                "vault": (vault_digest, lambda: base_ok() and vault.verify(args.inventory, args.inventory_sha256,
                                                                           args.disk_by_id, args.disk_serial)),
            },
        )
        print(json.dumps({"schema": 1, "task": "restore-stage", "result": result,
                          "snapshot": args.snapshot, "destination": args.destination,
                          "liveRestore": "not-performed"}))
        return 0
    except (OSError, ValueError, state.StateError, restore.RestorePlanError) as exc:
        print("first-boot staging: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
