#!/usr/bin/env python3
"""Preview an explicit restore mapping without modifying the filesystem."""

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import stat
import re
import sys

import first_boot_restore
import first_boot_integrity
import first_boot_restore_copy
import first_boot_stage_workflow
import first_boot_state
import first_boot_step
import first_boot_version

MAX_MANIFEST = 1024 * 1024


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise first_boot_restore.RestorePlanError("duplicate manifest field")
        result[key] = value
    return result


def read_manifest(path):
    candidate = Path(path)
    if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
        raise first_boot_restore.RestorePlanError("manifest path must be absolute without symlinks")
    fd = os.open(candidate, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_MANIFEST:
            raise first_boot_restore.RestorePlanError("manifest is not a bounded regular file")
        with os.fdopen(fd, "rb") as handle:
            fd = None
            data = handle.read(MAX_MANIFEST + 1)
        if len(data) > MAX_MANIFEST:
            raise first_boot_restore.RestorePlanError("manifest exceeds size limit")
        manifest = json.loads(data, object_pairs_hook=_unique)
    finally:
        if fd is not None:
            os.close(fd)
    if (not isinstance(manifest, dict) or not {"schema", "staging", "mappings"} <= set(manifest)
            or set(manifest) - {"schema", "staging", "mappings", "sqlite", "snapshot", "credentialPolicy"}
            or type(manifest["schema"]) is not int or manifest["schema"] != 1):
        raise first_boot_restore.RestorePlanError("invalid restore manifest")
    return manifest


def make_plan(manifest_path, state_dir=None, *, allow_matching_destinations=False):
        manifest = read_manifest(manifest_path)
        result = first_boot_restore.plan(manifest["staging"], manifest["mappings"])
        credential_policy = manifest.get("credentialPolicy", "unspecified")
        if credential_policy not in ("unspecified", "excluded", "enrolled"):
            raise first_boot_restore.RestorePlanError("invalid credential restore policy")
        result["credentialPolicy"] = credential_policy
        if allow_matching_destinations:
            for mapping in result["mappings"]:
                if (mapping["status"] == "conflict"
                        and first_boot_restore_copy.matches_mapping(manifest["staging"], mapping)):
                    # Reconstruct the approved conflict-free plan only for a
                    # destination whose complete content and ownership match.
                    mapping["status"] = "available"
        databases = manifest.get("sqlite", [])
        if (not isinstance(databases, list) or len(databases) > 256
                or any(not isinstance(path, str) for path in databases)
                or len(set(databases)) != len(databases)):
            raise first_boot_restore.RestorePlanError("invalid SQLite selection")
        sources = [PurePosixPath(item["source"]) for item in result["mappings"]]
        for database in databases:
            path = PurePosixPath(database)
            if not any(path == source or source in path.parents for source in sources):
                raise first_boot_restore.RestorePlanError("SQLite selection is outside mapped sources")
        detected = first_boot_integrity.discover_sqlite(manifest["staging"], result["mappings"])
        if not set(detected).issubset(databases):
            raise first_boot_restore.RestorePlanError("mapped SQLite database must be explicitly selected for integrity checking")
        result["detectedSqlite"] = detected
        result["sqliteChecks"] = [first_boot_integrity.verify_sqlite(manifest["staging"], database)
                                  for database in databases]
        snapshot = manifest.get("snapshot")
        if snapshot is not None and (not isinstance(snapshot, str) or not re.fullmatch(r"[0-9a-f]{64}", snapshot)):
            raise first_boot_restore.RestorePlanError("snapshot must be a full lowercase snapshot ID")
        result["staging"] = manifest["staging"]
        result["snapshot"] = snapshot
        if state_dir:
            if snapshot is None:
                raise first_boot_restore.RestorePlanError("staging evidence requires an explicit snapshot")
            result["stagingEvidence"] = first_boot_stage_workflow.verified_receipt(
                state_dir, snapshot, manifest["staging"])
            result["stagingVerification"] = "recorded-and-fingerprint-matched"
        else:
            result["stagingVerification"] = "not-checked"
        review = json.dumps(result, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()
        code = first_boot_version.code_digest("first_boot_restore_plan.py", "first_boot_restore.py",
                                              "first_boot_integrity.py", "first_boot_restore_copy.py",
                                              "first_boot_restore_apply.py", "first_boot_stage_workflow.py",
                                              "first_boot_restore_stage.py", "first_boot_state.py", "first_boot_step.py")
        result["reviewSha256"] = hashlib.sha256(b"insta-nix-restore-review-v1\0" + review + code).hexdigest()
        return result


def main(argv=None):
    parser = argparse.ArgumentParser(description="Review restore mappings without writing restored data")
    parser.add_argument("manifest", help="absolute path to a schema-1 restore mapping JSON file")
    parser.add_argument("--state-dir", help="optional private first-boot state directory for staging evidence")
    parser.add_argument("--approve-review", help="explicitly record approval of the exact reviewed SHA-256")
    parser.add_argument("--confirm-credentials", help="repeat review SHA-256 to confirm explicit credential enrollment")
    args = parser.parse_args(argv)
    if args.approve_review and not args.state_dir:
        parser.error("--approve-review requires --state-dir")
    if args.confirm_credentials and not args.approve_review:
        parser.error("--confirm-credentials requires --approve-review")
    try:
        result = make_plan(args.manifest, args.state_dir)
        if args.approve_review:
            if (not re.fullmatch(r"[0-9a-f]{64}", args.approve_review)
                    or result["reviewSha256"] != args.approve_review
                    or any(item["status"] != "available" for item in result["mappings"])):
                raise first_boot_restore.RestorePlanError("review digest differs or destination conflict exists")
            if result["credentialPolicy"] == "unspecified":
                raise first_boot_restore.RestorePlanError("declare whether selected paths contain credentials")
            if result["credentialPolicy"] == "enrolled" and args.confirm_credentials != args.approve_review:
                raise first_boot_restore.RestorePlanError("explicit credential enrollment confirmation is required")
            if result["credentialPolicy"] != "enrolled" and args.confirm_credentials:
                raise first_boot_restore.RestorePlanError("credential confirmation requires enrolled policy")
            staged = first_boot_state.status(args.state_dir)["tasks"]["restore-stage"]
            stage_digest = staged.get("inputDigest")
            def verify_review():
                return make_plan(args.manifest, args.state_dir)["reviewSha256"] == args.approve_review
            def verify_stage():
                first_boot_stage_workflow.verified_receipt(args.state_dir, result["snapshot"], result["staging"])
                return True
            approval = first_boot_step.run_step(args.state_dir, "restore-review", args.approve_review,
                                                apply=lambda: None, verify=verify_review,
                                                prerequisites={"restore-stage": (stage_digest, verify_stage)})
            result["reviewApproval"] = approval
        print(json.dumps(result, indent=2, sort_keys=True))
        return 1 if any(item["status"] == "conflict" for item in result["mappings"]) else 0
    except (first_boot_restore.RestorePlanError, first_boot_state.StateError, OSError, ValueError, TypeError) as exc:
        print("restore plan: " + str(exc), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
