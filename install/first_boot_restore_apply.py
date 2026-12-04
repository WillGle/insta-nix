#!/usr/bin/env python3
"""Apply explicitly approved mappings without overwriting existing data."""

import argparse
import json
import os
from pathlib import Path
import re
import sys

import first_boot_base as base
import first_boot_restore as restore
import first_boot_restore_copy as copy
import first_boot_restore_plan as plan
import first_boot_stage_workflow as staging
import first_boot_state as state
import first_boot_step as step
import first_boot_secrets as secrets
import first_boot_vault as vault


def live_prerequisites(args):
    """Recheck journal bindings and live state; a recorded marker is not proof."""
    records = state.status(args.state_dir)["tasks"]
    manifest = secrets.manifest_bytes(args.secret_manifest)
    vault.read_inventory(args.inventory, args.inventory_sha256)
    checks = (
        ("base", base.input_digest(args.expected_system),
         lambda: base.verify(args.expected_system, args.transition_config, args.transition_sha256)),
        ("secrets", secrets.input_digest(args.secret_checker, manifest),
         lambda: secrets.verify(args.secret_checker, args.secret_manifest, manifest)),
        ("vault", vault.input_digest(args.inventory_sha256, args.disk_by_id, args.disk_serial),
         lambda: vault.verify(args.inventory, args.inventory_sha256, args.disk_by_id, args.disk_serial)),
    )
    for name, digest, check in checks:
        record = records[name]
        if record.get("status") != "complete" or record.get("inputDigest") != digest or not check():
            raise state.StateError("live restore prerequisite is not verified: " + name)
    return True


def main(argv=None):
    parser = argparse.ArgumentParser(description="Apply a separately reviewed restore without overwriting")
    parser.add_argument("manifest")
    parser.add_argument("--state-dir", required=True)
    parser.add_argument("--apply-review", required=True, help="repeat the full approved review digest")
    parser.add_argument("--confirm-credentials", help="repeat review SHA-256 to confirm enrolled credential restore")
    for option in ("expected-system", "secret-manifest", "secret-checker", "inventory",
                   "inventory-sha256", "disk-by-id", "disk-serial"):
        parser.add_argument("--" + option, required=True)
    base.add_transition_arguments(parser)
    args = parser.parse_args(argv)
    if not re.fullmatch(r"[0-9a-f]{64}", args.apply_review):
        parser.error("--apply-review requires the full approved digest")
    try:
        recorded = state.status(args.state_dir)["tasks"]
        review = recorded["restore-review"]
        if review.get("status") != "complete" or review.get("inputDigest") != args.apply_review:
            raise state.StateError("matching review approval is required")
        previous = recorded["restore-apply"]
        allow_resume = previous.get("status") in ("started", "failed", "complete") and previous.get("inputDigest") == args.apply_review
        initial = plan.make_plan(args.manifest, args.state_dir, allow_matching_destinations=allow_resume)
        if (initial["reviewSha256"] != args.apply_review
                or any(item["status"] != "available" for item in initial["mappings"])):
            raise restore.RestorePlanError("approved review changed or a destination conflicts")
        if initial["credentialPolicy"] == "unspecified":
            raise restore.RestorePlanError("credential restore policy is unspecified")
        if initial["credentialPolicy"] == "enrolled" and args.confirm_credentials != args.apply_review:
            raise restore.RestorePlanError("explicit credential enrollment confirmation is required")
        if initial["credentialPolicy"] != "enrolled" and args.confirm_credentials:
            raise restore.RestorePlanError("credential confirmation requires enrolled policy")

        def current_plan():
            current = plan.make_plan(args.manifest, args.state_dir, allow_matching_destinations=True)
            if (current["reviewSha256"] != args.apply_review
                    or any(item["status"] != "available" for item in current["mappings"])):
                raise restore.RestorePlanError("approved review changed or a destination conflicts")
            return current

        def verify_review():
            current_plan()
            staging.verified_receipt(args.state_dir, initial["snapshot"], initial["staging"])
            return True

        def verify_applied():
            live_prerequisites(args)
            current = current_plan()
            return all(copy.matches_mapping(current["staging"], item) for item in current["mappings"])

        def apply():
            for index in range(len(initial["mappings"])):
                live_prerequisites(args)
                current = current_plan()
                item = current["mappings"][index]
                if os.path.lexists(Path(item["destination"])):
                    if not copy.matches_mapping(current["staging"], item):
                        raise restore.RestorePlanError("restore destination changed")
                else:
                    copy.copy_mapping(current["staging"], item)

        result = step.run_step(args.state_dir, "restore-apply", args.apply_review,
                               apply=apply, verify=verify_applied,
                               prerequisites={"restore-review": (args.apply_review, verify_review)})
        print(json.dumps({"schema": 1, "task": "restore-apply", "result": result,
                          "reviewSha256": args.apply_review}))
        return 0
    except (OSError, ValueError, TypeError, restore.RestorePlanError, state.StateError) as exc:
        print("restore apply: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
