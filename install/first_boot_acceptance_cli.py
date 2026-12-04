#!/usr/bin/env python3
"""Review or verify first-boot acceptance using an explicit owner contract."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sys
from types import SimpleNamespace

import first_boot_acceptance as acceptance
import first_boot_deployment as deployment
import first_boot_reconcile as reconcile
import first_boot_restore_apply as restore_apply
import first_boot_restore_copy as restore_copy
import first_boot_restore_plan as restore_plan
import first_boot_state as state


def read_contract(path):
    candidate = Path(path)
    if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
        raise state.StateError("acceptance contract must be absolute without symlinks")
    content = deployment._bounded_file(candidate, 1024 * 1024)
    value = json.loads(content, object_pairs_hook=state._pairs)
    required = {"schema", "release", "base", "reconcile", "restoreManifest", "restoreReview", "ownerActions"}
    if not isinstance(value, dict) or set(value) != required or type(value["schema"]) is not int or value["schema"] != 1:
        raise state.StateError("invalid acceptance contract")
    actions = value["ownerActions"]
    if (not isinstance(actions, dict) or set(actions) != {"login", "oauth", "mfa", "applicationVerification"}
            or any(item not in ("pending", "completed", "not-applicable") for item in actions.values())):
        raise state.StateError("invalid owner action state")
    release_keys = {"bundle", "manifest_digest", "trust_anchor", "trust_anchor_digest", "identity", "revision",
                    "tag", "profile", "expected_inventory_digest", "expected_system"}
    if not isinstance(value["release"], dict) or set(value["release"]) != release_keys:
        raise state.StateError("invalid accepted release")
    base_keys = {"expected_system", "transition_config", "transition_sha256", "secret_manifest", "secret_checker",
                 "inventory", "inventory_sha256", "disk_by_id", "disk_serial"}
    if not isinstance(value["base"], dict) or set(value["base"]) != base_keys:
        raise state.StateError("invalid accepted base and enrollment inputs")
    apps = value["reconcile"]
    if not isinstance(apps, dict) or set(apps) != {"system-apps", "user-apps", "tools"}:
        raise state.StateError("all reconciliation scopes must be specified")
    for item in apps.values():
        if not isinstance(item, dict) or set(item) != {"executable", "manifest", "owner_uid"}:
            raise state.StateError("invalid reconciliation inputs")
    if (not isinstance(value["restoreManifest"], str) or not value["restoreManifest"].startswith("/")
            or not isinstance(value["restoreReview"], str) or not state.DIGEST.fullmatch(value["restoreReview"])):
        raise state.StateError("invalid accepted restore")
    return value, hashlib.sha256(content).hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Review or verify first-boot acceptance")
    parser.add_argument("--state-dir", required=True)
    parser.add_argument("--contract", required=True)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--confirm-contract")
    args = parser.parse_args(argv)
    if args.confirm_contract and not args.apply:
        parser.error("--confirm-contract requires --apply")
    try:
        contract, digest = read_contract(args.contract)
        if not args.apply:
            print(json.dumps({"schema": 1, "mode": "plan", "contractSha256": digest,
                              "ownerActions": contract["ownerActions"], "liveVerification": "not-run"}))
            return 0
        if not re.fullmatch(r"[0-9a-f]{64}", args.confirm_contract or "") or args.confirm_contract != digest:
            raise state.StateError("exact owner contract confirmation is required")
        if "pending" in contract["ownerActions"].values():
            raise state.StateError("owner actions remain pending")
        if os.geteuid() != 0:
            raise state.StateError("acceptance controller must run as root")
        release = contract["release"]
        base = SimpleNamespace(state_dir=args.state_dir, **contract["base"])
        if release["expected_inventory_digest"] != base.inventory_sha256:
            raise state.StateError("release and enrollment inventory differ")

        def verify_release():
            return (restore_apply.live_prerequisites(base) and deployment.verify(**release)
                    and read_contract(args.contract)[1] == digest)

        prereqs = {"deployment": (deployment.input_digest(release), verify_release)}
        for task, item in contract["reconcile"].items():
            request = dict(system=release["expected_system"], task=task, **item)
            task_digest = reconcile.input_digest(**request)
            def verify_scope(request=request, task_digest=task_digest):
                if not verify_release() or not reconcile.inputs_in_closure(request["system"], request["executable"], request["manifest"]):
                    return False
                if request["task"] == "system-apps":
                    return reconcile.verify(**{key: request[key] for key in ("task", "executable", "manifest", "owner_uid")})
                return reconcile.run_user_scope(approval=task_digest, apply_requested=False, **request)
            prereqs[task] = (task_digest, verify_scope)

        def verify_restore():
            if not restore_apply.live_prerequisites(base):
                return False
            result = restore_plan.make_plan(contract["restoreManifest"], args.state_dir,
                                            allow_matching_destinations=True)
            return (result["reviewSha256"] == contract["restoreReview"]
                    and all(item["status"] == "available" and restore_copy.matches_mapping(result["staging"], item)
                            for item in result["mappings"]))
        prereqs["restore-apply"] = (contract["restoreReview"], verify_restore)
        result = acceptance.run(state_dir=args.state_dir, prerequisites=prereqs, acceptance_digest=digest,
                                verify_acceptance=lambda: read_contract(args.contract)[1] == digest)
        print(json.dumps({"schema": 1, "task": "acceptance", "result": result, "contractSha256": digest}))
        return 0
    except (OSError, ValueError, TypeError, KeyError, state.StateError) as exc:
        print("first-boot acceptance: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
