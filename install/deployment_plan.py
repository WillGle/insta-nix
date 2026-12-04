"""Read-only deployment plan; no activation or rollback operations."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import subprocess

import deployment_checks as checks
import deployment_contract as contract
import deployment_rollback as rollback
import first_boot_deployment as release_verifier
import first_boot_state as state
import first_boot_vault as vault


def read_json(path, limit=1048576):
    candidate = Path(path)
    if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
        raise ValueError("evidence path must be absolute without symlinks")
    raw = release_verifier._bounded_file(candidate, limit)
    return json.loads(raw, object_pairs_hook=state._pairs), raw


def inspect(value, *, bundle, trust_anchor, identity, profile, inventory, backup_status,
            recovery_plan, host_identity, gc_root):
    """Return explicit checks and closure diff; no state is changed."""
    contract.validate(value)
    evidence = {}
    def record(name, check):
        try:
            evidence[name] = "PASS" if check() else "FAIL"
        except (OSError, ValueError, TypeError, subprocess.SubprocessError):
            evidence[name] = "FAIL"
    def file_matches(path, expected):
        candidate = Path(path)
        if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
            return False
        return hashlib.sha256(release_verifier._bounded_file(candidate, 1048576)).hexdigest() == expected
    def verified_host():
        identity, raw_identity = read_json(host_identity)
        if hashlib.sha256(raw_identity).hexdigest() != value["hostIdentitySha256"]:
            return False
        sidecar, raw_inventory = read_json(inventory)
        if (hashlib.sha256(raw_inventory).hexdigest() != value["inventorySha256"]
                or not isinstance(identity, dict) or not isinstance(sidecar, dict) or sidecar.get("identity") != identity):
            return False
        disk, serial = identity.get("osWholeDiskById"), identity.get("osSerial")
        if not isinstance(disk, str) or not isinstance(serial, str):
            return False
        digest = hashlib.sha256(raw_inventory).hexdigest()
        return (vault.verify(inventory, digest, disk, serial)
                and read_json(host_identity)[1] == raw_identity and read_json(inventory)[1] == raw_inventory)
    record("live-host-identity", verified_host)
    record("recovery-plan", lambda: file_matches(recovery_plan, value["recoveryPlanSha256"]))
    record("release", lambda: release_verifier.verify(
        bundle=bundle, manifest_digest=value["manifestSha256"], trust_anchor=trust_anchor,
        trust_anchor_digest=value["trustAnchorSha256"], identity=identity, revision=value["revision"],
        tag=value["tag"], profile=profile, expected_inventory_digest=value["inventorySha256"],
        expected_system=value["system"], require_running=False))
    record("known-good-active", lambda: os.path.realpath("/run/current-system") == value["knownGood"])
    record("booted-known-good", lambda: os.path.realpath("/run/booted-system") == value["knownGood"])
    record("known-good-root", lambda: checks.gc_root_protects(value["knownGood"], gc_root))
    record("known-good-boot-entry", lambda: evidence.get("live-host-identity") == "PASS"
           and checks.boot_entry_present(value["knownGood"]))
    record("known-good-closure", lambda: rollback.closure_valid(value["knownGood"]))
    record("candidate-closure", lambda: rollback.closure_valid(value["system"]))
    record("backup", lambda: checks.backup_fresh(read_json(backup_status)[0], value["backupRepositoryId"],
                                                  value["backupMaxAgeSeconds"], datetime.datetime.now(datetime.timezone.utc)))
    record("free-space", lambda: os.statvfs("/nix/store").f_bavail * os.statvfs("/nix/store").f_frsize >= value["minimumFreeBytes"])
    diff = ""
    try:
        result = subprocess.run(["nix", "store", "diff-closures", value["knownGood"], value["system"]],
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                timeout=120, check=False, env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        if result.returncode == 0 and len(result.stdout) <= 1048576:
            diff = result.stdout.decode("utf-8")
            evidence["closure-diff"] = "PASS"
        else:
            evidence["closure-diff"] = "FAIL"
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        evidence["closure-diff"] = "FAIL"
    return {"schema": 1, "mode": "plan", "contractSha256": contract.digest(value), "checks": evidence,
            "closureDiff": diff, "optionalHealth": "UNKNOWN", "activation": "not-performed"}
