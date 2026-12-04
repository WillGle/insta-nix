"""Validate explicit immutable inputs for a controlled deployment plan.

This module only validates data; it does not prove signatures, backup health,
host identity, GC protection, or authorize activation.
"""
import hashlib
import json
import re

SYSTEM = re.compile(r"/nix/store/[a-z0-9]{32}-nixos-system-[^/\s]+\Z")
SHA256 = re.compile(r"[0-9a-f]{64}\Z")
REVISION = re.compile(r"[0-9a-f]{40}\Z")
TAG = re.compile(r"release-stable-[A-Za-z0-9][A-Za-z0-9._-]*\Z")


def validate(value):
    keys = {"schema", "revision", "tag", "manifestSha256", "inventorySha256", "trustAnchorSha256", "system",
            "knownGood", "hostIdentitySha256", "backupRepositoryId", "backupMaxAgeSeconds",
            "minimumFreeBytes", "recoveryPlanSha256", "watchdogSeconds", "healthPolicy"}
    if not isinstance(value, dict) or set(value) != keys or type(value["schema"]) is not int or value["schema"] != 1:
        raise ValueError("invalid deployment contract")
    for field in ("manifestSha256", "inventorySha256", "trustAnchorSha256", "hostIdentitySha256", "backupRepositoryId", "recoveryPlanSha256"):
        if not isinstance(value[field], str) or not SHA256.fullmatch(value[field]):
            raise ValueError("invalid deployment digest: " + field)
    if not isinstance(value["revision"], str) or not REVISION.fullmatch(value["revision"]):
        raise ValueError("immutable revision required")
    if not isinstance(value["tag"], str) or not TAG.fullmatch(value["tag"]) or ".." in value["tag"]:
        raise ValueError("approved immutable release tag required")
    for field in ("system", "knownGood"):
        if not isinstance(value[field], str) or not SYSTEM.fullmatch(value[field]):
            raise ValueError("invalid system closure: " + field)
    if value["system"] == value["knownGood"]:
        raise ValueError("candidate and known-good closures must differ")
    for field, minimum, maximum in (("backupMaxAgeSeconds", 1, 31536000),
                                    ("minimumFreeBytes", 1, 2**63 - 1),
                                    ("watchdogSeconds", 60, 3600)):
        if type(value[field]) is not int or not minimum <= value[field] <= maximum:
            raise ValueError("invalid deployment limit: " + field)
    import deployment_health
    deployment_health.validate_policy(value["healthPolicy"])
    return value


def digest(value):
    encoded = json.dumps(validate(value), sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()
    return hashlib.sha256(b"insta-nix-deployment-contract-v1\0" + encoded).hexdigest()
