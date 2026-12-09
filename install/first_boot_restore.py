"""Read-only restore mapping review; never writes restored or live data."""

import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import stat
import errno


class RestorePlanError(ValueError):
    """Restore input is ambiguous, unsafe or cannot be inspected."""


def _list_xattrs(entry):
    """Return xattr names, treating unsupported filesystems as having none."""
    try:
        return sorted(os.listxattr(entry, follow_symlinks=False))
    except OSError as exc:
        if exc.errno in (errno.ENOTSUP, errno.EOPNOTSUPP, errno.ENOSYS):
            return []
        raise


def _canonical_existing(path):
    candidate = Path(path)
    if not candidate.is_absolute() or str(candidate) != str(path):
        raise RestorePlanError("path must be canonical and absolute")
    try:
        if candidate.resolve(strict=True) != candidate:
            raise RestorePlanError("path contains symlinks or traversal")
    except OSError as exc:
        raise RestorePlanError("path is unavailable") from exc
    return candidate


def _inspect_tree(path, *, allow_symlinks=False, require_copyable=False):
    """Hash selected content and metadata without following symbolic links."""
    digest = hashlib.sha256()
    directories = {}
    def version(info):
        return (info.st_dev, info.st_ino, info.st_mode, info.st_uid, info.st_gid,
                info.st_nlink, info.st_size, info.st_mtime_ns, info.st_ctime_ns)
    def record(entry, relative):
        info = entry.lstat()
        if not stat.S_ISREG(info.st_mode) and not stat.S_ISDIR(info.st_mode) and not (allow_symlinks and stat.S_ISLNK(info.st_mode)):
            raise RestorePlanError("source contains symlink or special file")
        if require_copyable and stat.S_ISREG(info.st_mode) and info.st_nlink > 1:
            raise RestorePlanError("source has hard links that cannot be preserved")
        if require_copyable and not stat.S_ISLNK(info.st_mode) and stat.S_IMODE(info.st_mode) & 0o7000:
            raise RestorePlanError("source has special permission bits that cannot be preserved")
        attributes = _list_xattrs(entry)
        if require_copyable and attributes:
            raise RestorePlanError("source has extended attributes that cannot be preserved")
        if stat.S_ISDIR(info.st_mode):
            directories[entry] = version(info)
        metadata = [relative, stat.S_IFMT(info.st_mode), stat.S_IMODE(info.st_mode),
                    info.st_uid, info.st_gid, info.st_size, len(attributes)]
        digest.update(json.dumps(metadata, ensure_ascii=True, separators=(",", ":")).encode() + b"\n")
        for name in attributes:
            value = os.getxattr(entry, name, follow_symlinks=False)
            digest.update(json.dumps([name, len(value)], ensure_ascii=True, separators=(",", ":")).encode() + b"\n")
            digest.update(value)
        if stat.S_ISLNK(info.st_mode):
            digest.update(os.fsencode(os.readlink(entry)))
            after = entry.lstat()
            if version(info) != version(after):
                raise RestorePlanError("source changed during inspection")
        if stat.S_ISREG(info.st_mode):
            fd = os.open(entry, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            try:
                before = os.fstat(fd)
                if not stat.S_ISREG(before.st_mode) or version(info) != version(before):
                    raise RestorePlanError("source changed during inspection")
                while True:
                    chunk = os.read(fd, 1024 * 1024)
                    if not chunk:
                        break
                    digest.update(chunk)
                after = os.fstat(fd)
                if version(before) != version(after):
                    raise RestorePlanError("source changed during inspection")
            finally:
                os.close(fd)
    try:
        record(path, ".")
        if path.is_dir():
            for root, dirs, files in os.walk(path, followlinks=False, onerror=lambda exc: (_ for _ in ()).throw(exc)):
                dirs.sort()
                files.sort()
                for name in dirs + files:
                    entry = Path(root) / name
                    record(entry, entry.relative_to(path).as_posix())
        for directory, before in directories.items():
            if before != version(directory.lstat()):
                raise RestorePlanError("source directory changed during inspection")
    except OSError as exc:
        raise RestorePlanError("source cannot be inspected") from exc
    return digest.hexdigest()


def _review_symlinks(path, expected_digest):
    """List links for owner review without following them or accepting races."""
    links = []
    try:
        if path.is_dir():
            for root, dirs, files in os.walk(path, followlinks=False, onerror=lambda exc: (_ for _ in ()).throw(exc)):
                for name in sorted(dirs + files):
                    entry = Path(root) / name
                    if entry.is_symlink():
                        links.append({"path": entry.relative_to(path).as_posix(), "target": os.readlink(entry)})
                        if len(links) > 4096:
                            raise RestorePlanError("too many symlinks for owner review")
        if _inspect_tree(path, allow_symlinks=True, require_copyable=True) != expected_digest:
            raise RestorePlanError("source changed during symlink review")
    except OSError as exc:
        raise RestorePlanError("source symlinks cannot be reviewed") from exc
    return sorted(links, key=lambda item: item["path"])


def plan(staging, mappings):
    """Describe conflicts for explicit source-to-new-destination mappings.

    This is a preview, not an approval or a safe-to-apply guarantee. Callers
    must revalidate after review and perform file writes through a separate,
    approved restore implementation.
    """
    staging = _canonical_existing(staging)
    if not staging.is_dir() or not isinstance(mappings, list) or not mappings:
        raise RestorePlanError("staging directory and mappings are required")
    result, destinations = [], []
    for mapping in mappings:
        if not isinstance(mapping, dict) or set(mapping) != {"source", "destination", "uid", "gid"}:
            raise RestorePlanError("invalid restore mapping")
        raw = mapping["source"]
        if not isinstance(raw, str) or not raw or raw.startswith("/"):
            raise RestorePlanError("source must be relative to staging")
        source_path = PurePosixPath(raw)
        if str(source_path) != raw or any(part in (".", "..") for part in source_path.parts):
            raise RestorePlanError("source traversal is forbidden")
        source = _canonical_existing(staging / raw)
        if staging not in source.parents:
            raise RestorePlanError("source is outside staging")
        source_digest = _inspect_tree(source, allow_symlinks=True, require_copyable=True)
        symlinks = _review_symlinks(source, source_digest)
        destination = mapping["destination"]
        if not isinstance(destination, str) or not destination.startswith("/"):
            raise RestorePlanError("destination must be absolute")
        target = Path(destination)
        if str(target) != destination or target == Path("/") or any(part in (".", "..") for part in target.parts):
            raise RestorePlanError("destination traversal is forbidden")
        parent = _canonical_existing(target.parent)
        if not parent.is_dir() or staging == parent or staging in parent.parents:
            raise RestorePlanError("destination parent is unsafe")
        parent_info = parent.stat()
        if type(mapping["uid"]) is not int or type(mapping["gid"]) is not int or min(mapping["uid"], mapping["gid"]) < 0:
            raise RestorePlanError("explicit destination ownership is required")
        if any(target == other or target in other.parents or other in target.parents for other in destinations):
            raise RestorePlanError("destination mappings overlap")
        destinations.append(target)
        result.append({"source": raw, "sourceSha256": source_digest, "symlinks": symlinks, "destination": destination,
                       "destinationParent": {"device": parent_info.st_dev, "inode": parent_info.st_ino},
                       "uid": mapping["uid"], "gid": mapping["gid"],
                       "status": "conflict" if os.path.lexists(target) else "available"})
    return {"schema": 1, "mode": "review-only", "approved": False, "mappings": result}
