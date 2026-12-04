"""Read an explicitly pinned signed-release transition without activation."""

import hashlib
import json
import os
from pathlib import Path
import stat

import first_boot_state as state


def read_config(path, digest):
    if not isinstance(digest, str) or not state.DIGEST.fullmatch(digest):
        raise state.StateError("invalid transition configuration digest")
    candidate = Path(path)
    if not candidate.is_absolute() or candidate.resolve(strict=True) != candidate:
        raise state.StateError("transition configuration must be absolute without symlinks")
    fd = os.open(candidate, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > 65536:
            raise state.StateError("unsafe transition configuration")
        with os.fdopen(fd, "rb") as handle:
            fd = None
            content = handle.read(65537)
    finally:
        if fd is not None:
            os.close(fd)
    if len(content) > 65536 or hashlib.sha256(content).hexdigest() != digest:
        raise state.StateError("transition configuration digest mismatch")
    data = json.loads(content, object_pairs_hook=state._pairs)
    keys = {"bundle", "manifest_digest", "trust_anchor", "trust_anchor_digest", "identity",
            "revision", "tag", "profile", "expected_inventory_digest", "expected_system"}
    if not isinstance(data, dict) or set(data) != keys or not all(isinstance(value, str) for value in data.values()):
        raise state.StateError("invalid transition configuration")
    return data


def verify(path, digest, booted_system):
    # Imported lazily to avoid a base -> transition -> deployment cycle.
    import first_boot_deployment as deployment
    config = read_config(path, digest)
    if config["expected_system"] != booted_system:
        return False
    return deployment.verify(**config) and read_config(path, digest) == config
