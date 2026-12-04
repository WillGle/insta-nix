"""Read-only checks for explicitly selected staged SQLite exports."""

import os
from pathlib import Path, PurePosixPath
import sqlite3
import stat
from urllib.parse import quote

from first_boot_restore import RestorePlanError, _canonical_existing, _inspect_tree


def discover_sqlite(staging, mappings):
    """Identify plaintext SQLite files in mapped sources without following links."""
    root = _canonical_existing(staging)
    found = set()
    try:
        for mapping in mappings:
            source = _canonical_existing(root / mapping["source"])
            if root not in source.parents:
                raise RestorePlanError("mapped source is outside staging")
            def inspect(path):
                before = path.lstat()
                if not stat.S_ISREG(before.st_mode):
                    return
                fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
                try:
                    opened = os.fstat(fd)
                    if (opened.st_dev, opened.st_ino) != (before.st_dev, before.st_ino):
                        raise RestorePlanError("source changed during database discovery")
                    if os.read(fd, 16) == b"SQLite format 3\x00":
                        found.add(path.relative_to(root).as_posix())
                        if len(found) > 256:
                            raise RestorePlanError("too many SQLite databases for review")
                    after = os.fstat(fd)
                    if (opened.st_size, opened.st_mtime_ns, opened.st_ctime_ns) != (after.st_size, after.st_mtime_ns, after.st_ctime_ns):
                        raise RestorePlanError("source changed during database discovery")
                finally:
                    os.close(fd)
            inspect(source)
            if source.is_dir():
                for directory, _dirs, files in os.walk(source, followlinks=False, onerror=lambda exc: (_ for _ in ()).throw(exc)):
                    for name in files:
                        inspect(Path(directory) / name)
            if _inspect_tree(source, allow_symlinks=True, require_copyable=True) != mapping["sourceSha256"]:
                raise RestorePlanError("source changed during database discovery")
    except OSError as exc:
        raise RestorePlanError("SQLite discovery could not inspect source") from exc
    return sorted(found)


def verify_sqlite(staging, relative_path):
    """Check an offline exported database; no WAL or rollback journal allowed.

    This verifies SQLite structural integrity only. It does not establish
    snapshot provenance, application-level correctness, or restore approval.
    """
    staging = _canonical_existing(staging)
    if not staging.is_dir() or not isinstance(relative_path, str) or not relative_path or relative_path.startswith("/"):
        raise RestorePlanError("invalid staged SQLite path")
    relative = PurePosixPath(relative_path)
    if str(relative) != relative_path or any(part in (".", "..") for part in relative.parts):
        raise RestorePlanError("SQLite path traversal is forbidden")
    path = _canonical_existing(staging / relative_path)
    if staging not in path.parents:
        raise RestorePlanError("SQLite database is outside staging")
    try:
        before = path.stat(follow_symlinks=False)
        if not stat.S_ISREG(before.st_mode) or before.st_size == 0:
            raise RestorePlanError("SQLite database is not a nonempty regular file")
        for suffix in ("-wal", "-shm", "-journal"):
            if os.path.lexists(str(path) + suffix):
                raise RestorePlanError("SQLite sidecar exists; provide an offline verified export")
        # immutable=1 prevents SQLite from creating or changing sidecar files.
        uri = "file:" + quote(str(path), safe="/") + "?mode=ro&immutable=1"
        connection = sqlite3.connect(uri, uri=True)
        try:
            rows = connection.execute("PRAGMA integrity_check").fetchall()
        finally:
            connection.close()
        after = path.stat(follow_symlinks=False)
        if (before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns, before.st_ctime_ns) != (
                after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns, after.st_ctime_ns):
            raise RestorePlanError("SQLite database changed during inspection")
        if any(os.path.lexists(str(path) + suffix) for suffix in ("-wal", "-shm", "-journal")):
            raise RestorePlanError("SQLite sidecar appeared during inspection")
        if rows != [("ok",)]:
            raise RestorePlanError("SQLite integrity check failed")
    except (OSError, sqlite3.Error) as exc:
        raise RestorePlanError("SQLite database could not be verified") from exc
    return {"schema": 1, "source": relative_path, "integrity": "ok",
            "snapshotProvenance": "not-checked", "approved": False}
