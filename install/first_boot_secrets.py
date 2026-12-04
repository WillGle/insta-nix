#!/usr/bin/env python3
"""Verify an explicitly enrolled C01 secret manifest without reading secrets."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

import first_boot_base as base
import first_boot_state as state
import first_boot_step as step
import first_boot_version

STORE_EXE = re.compile(r"/nix/store/[a-z0-9]{32}-[^/\s]+/bin/secret-check\Z")


def manifest_bytes(path):
    candidate = Path(path)
    if not candidate.is_absolute() or str(candidate) != path:
        raise state.StateError("secret manifest path must be canonical and absolute")
    resolved = candidate.resolve(strict=True)
    # NixOS environment.etc entries are symlinks to immutable store files.
    # Ordinary paths remain acceptable only if no component is a symlink.
    if resolved != candidate and not str(resolved).startswith("/nix/store/"):
        raise state.StateError("secret manifest symlink must resolve inside the Nix store")
    fd = os.open(resolved, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > 1024 * 1024:
            raise state.StateError("secret manifest is unsafe or too large")
        with os.fdopen(fd, "rb") as handle:
            fd = None
            data = handle.read(1024 * 1024 + 1)
        if len(data) > 1024 * 1024:
            raise state.StateError("secret manifest is too large")
        if candidate.resolve(strict=True) != resolved:
            raise state.StateError("secret manifest mapping changed")
    finally:
        if fd is not None:
            os.close(fd)
    manifest = json.loads(data, object_pairs_hook=state._pairs)
    if (not isinstance(manifest, dict) or manifest.get("schema") != 1
            or manifest.get("backend") != "sops-nix" or not isinstance(manifest.get("secrets"), list)
            or not any(isinstance(item, dict) and item.get("required") is True for item in manifest["secrets"])):
        raise state.StateError("manifest must contain an explicitly enrolled required secret")
    names = set()
    for item in manifest["secrets"]:
        if (not isinstance(item, dict) or not isinstance(item.get("name"), str) or not item["name"]
                or item["name"] in names or type(item.get("required")) is not bool
                or any(not isinstance(item.get(field), str) or not item[field]
                       for field in ("path", "purpose", "application"))):
            raise state.StateError("invalid or duplicate secret metadata")
        names.add(item["name"])
    return data


def verify(checker, manifest, expected_manifest):
    if not STORE_EXE.fullmatch(checker):
        raise state.StateError("secret checker must be an immutable store executable")
    try:
        if manifest_bytes(manifest) != expected_manifest:
            return False
        result = subprocess.run([checker, "--manifest", manifest, "--json"], check=False,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=120,
                                env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        if result.returncode != 0 or len(result.stdout) > 1024 * 1024:
            return False
        report = json.loads(result.stdout, object_pairs_hook=state._pairs)
        expected = json.loads(expected_manifest, object_pairs_hook=state._pairs)
        if (not isinstance(report, dict) or report.get("schema") != 1
                or report.get("backend") != "sops-nix" or report.get("result") != "ok"
                or not isinstance(report.get("secrets"), list)):
            return False
        required = {item["name"]: item for item in expected["secrets"]}
        observed = {}
        for item in report["secrets"]:
            if (not isinstance(item, dict) or not isinstance(item.get("name"), str)
                    or item["name"] in observed or type(item.get("required")) is not bool):
                return False
            observed[item["name"]] = item
        if set(observed) != set(required):
            return False
        for name, metadata in required.items():
            item = observed[name]
            if (any(item.get(field) != metadata[field] for field in ("required", "path", "purpose", "application"))
                    or item.get("state") not in (("ok",) if metadata["required"] else ("ok", "optional-missing"))):
                return False
        return manifest_bytes(manifest) == expected_manifest
    except (OSError, ValueError, TypeError, subprocess.TimeoutExpired):
        return False


def input_digest(checker, content):
    if not STORE_EXE.fullmatch(checker):
        raise state.StateError("invalid secret checker")
    return hashlib.sha256(b"secrets-v1\0" + checker.encode() + b"\0" + content
                          + first_boot_version.code_digest("first_boot_secrets.py", "first_boot_state.py", "first_boot_step.py")).hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Verify explicitly enrolled first-boot credentials")
    parser.add_argument("--state-dir", required=True)
    parser.add_argument("--expected-system", required=True)
    base.add_transition_arguments(parser)
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--checker", required=True)
    args = parser.parse_args(argv)
    try:
        content = manifest_bytes(args.manifest)
        digest = input_digest(args.checker, content)
        def reject_missing():
            raise state.StateError("required secrets are not available or do not match metadata")
        result = step.run_step(args.state_dir, "secrets", digest, apply=reject_missing,
                               verify=lambda: verify(args.checker, args.manifest, content),
                               prerequisites={"base": (base.input_digest(args.expected_system),
                                                        lambda: base.verify(args.expected_system, args.transition_config,
                                                                            args.transition_sha256))})
        print(json.dumps({"schema": 1, "task": "secrets", "result": result}))
        return 0
    except (OSError, ValueError, state.StateError) as exc:
        print("first-boot secrets: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
