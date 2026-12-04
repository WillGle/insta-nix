"""Copy one reviewed staged mapping without overwriting an existing target.

This low-level helper does not grant approval. The caller must revalidate the
review digest, staging receipt, prerequisites and owner authorization before
using it. Partial temporary entries are preserved for manual recovery.
"""

import ctypes
import errno
import hashlib
import os
from pathlib import Path
import re
import stat
import uuid

from first_boot_restore import RestorePlanError, _canonical_existing, _inspect_tree


def _identity(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def _file_digest(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        before = os.fstat(fd)
        if not stat.S_ISREG(before.st_mode):
            raise RestorePlanError("restored path is not a regular file")
        digest = hashlib.sha256()
        while True:
            block = os.read(fd, 1024 * 1024)
            if not block:
                break
            digest.update(block)
        if _identity(before) != _identity(os.fstat(fd)):
            raise RestorePlanError("file changed while verifying restore")
        return digest.digest()
    finally:
        os.close(fd)


def matches_mapping(staging, mapping):
    """Compare source and destination content, mode and explicit ownership."""
    source_root = _canonical_existing(staging)
    source = _canonical_existing(source_root / mapping["source"])
    if source_root not in source.parents or _inspect_tree(source, allow_symlinks=True, require_copyable=True) != mapping["sourceSha256"]:
        raise RestorePlanError("source differs from reviewed content")
    target = Path(mapping["destination"])
    if not os.path.lexists(target):
        return False
    _canonical_existing(target)
    uid, gid = mapping["uid"], mapping["gid"]

    def compare(left, right):
        a, b = left.lstat(), right.lstat()
        if (stat.S_IFMT(a.st_mode) != stat.S_IFMT(b.st_mode)
                or (stat.S_IMODE(a.st_mode) & 0o777) != stat.S_IMODE(b.st_mode)
                or b.st_uid != uid or b.st_gid != gid or os.listxattr(right, follow_symlinks=False)):
            return False
        if stat.S_ISREG(a.st_mode):
            return b.st_nlink == 1 and _file_digest(left) == _file_digest(right)
        if stat.S_ISLNK(a.st_mode):
            return os.readlink(left) == os.readlink(right)
        if not stat.S_ISDIR(a.st_mode):
            raise RestorePlanError("special files cannot be applied")
        left_names, right_names = sorted(os.listdir(left)), sorted(os.listdir(right))
        return left_names == right_names and all(compare(left / name, right / name) for name in left_names)

    try:
        return compare(source, target) and _inspect_tree(source, allow_symlinks=True, require_copyable=True) == mapping["sourceSha256"]
    except OSError as exc:
        raise RestorePlanError("restored destination cannot be verified") from exc


def _copy_file(source_fd, destination_fd, name, info, uid, gid):
    source = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=source_fd)
    destination = None
    try:
        before = os.fstat(source)
        if not stat.S_ISREG(before.st_mode) or (before.st_dev, before.st_ino) != (info.st_dev, info.st_ino):
            raise RestorePlanError("source file changed while opening")
        destination = os.open(name, os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                              0o600, dir_fd=destination_fd)
        source_digest = hashlib.sha256()
        while True:
            block = os.read(source, 1024 * 1024)
            if not block:
                break
            source_digest.update(block)
            view = memoryview(block)
            while view:
                written = os.write(destination, view)
                if written == 0:
                    raise RestorePlanError("restore copy made no progress")
                view = view[written:]
        if _identity(before) != _identity(os.fstat(source)):
            raise RestorePlanError("source file changed while copying")
        os.fchown(destination, uid, gid)
        os.fchmod(destination, stat.S_IMODE(before.st_mode) & 0o777)
        os.fsync(destination)
        os.lseek(destination, 0, os.SEEK_SET)
        destination_digest = hashlib.sha256()
        while True:
            block = os.read(destination, 1024 * 1024)
            if not block:
                break
            destination_digest.update(block)
        if source_digest.digest() != destination_digest.digest():
            raise RestorePlanError("restored file verification failed")
    finally:
        if destination is not None:
            os.close(destination)
        os.close(source)


def _copy_directory(source_fd, destination_fd, uid, gid):
    for name in sorted(os.listdir(source_fd)):
        info = os.stat(name, dir_fd=source_fd, follow_symlinks=False)
        if stat.S_ISREG(info.st_mode):
            _copy_file(source_fd, destination_fd, name, info, uid, gid)
        elif stat.S_ISLNK(info.st_mode):
            link = os.readlink(name, dir_fd=source_fd)
            after = os.stat(name, dir_fd=source_fd, follow_symlinks=False)
            if _identity(info) != _identity(after):
                raise RestorePlanError("source symlink changed while copying")
            os.symlink(link, name, dir_fd=destination_fd)
            os.chown(name, uid, gid, dir_fd=destination_fd, follow_symlinks=False)
        elif stat.S_ISDIR(info.st_mode):
            source = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=source_fd)
            destination = None
            try:
                opened = os.fstat(source)
                if (opened.st_dev, opened.st_ino) != (info.st_dev, info.st_ino):
                    raise RestorePlanError("source directory changed while opening")
                os.mkdir(name, 0o700, dir_fd=destination_fd)
                destination = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=destination_fd)
                _copy_directory(source, destination, uid, gid)
                if _identity(opened) != _identity(os.fstat(source)):
                    raise RestorePlanError("source directory changed while copying")
                os.fchown(destination, uid, gid)
                os.fchmod(destination, stat.S_IMODE(opened.st_mode) & 0o777)
                os.fsync(destination)
            finally:
                if destination is not None:
                    os.close(destination)
                os.close(source)
        else:
            raise RestorePlanError("source contains a symlink or special file")


def _remove_empty_container_if_private(directory_fd, name):
    """Avoid removing an entry another principal can replace by name."""
    parent = os.fstat(directory_fd)
    if parent.st_uid == os.geteuid() and not stat.S_IMODE(parent.st_mode) & 0o022:
        os.rmdir(name, dir_fd=directory_fd)


def _open_private_container(directory_fd, name):
    fd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=directory_fd)
    info = os.fstat(fd)
    if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
        os.close(fd)
        raise RestorePlanError("temporary restore container is not private")
    return fd


def copy_mapping(staging, mapping):
    """Copy a single reviewed mapping; leave any partial temp entry intact."""
    required = {"source", "sourceSha256", "symlinks", "destination", "destinationParent", "uid", "gid", "status"}
    if not isinstance(mapping, dict) or set(mapping) != required or mapping["status"] != "available":
        raise RestorePlanError("mapping was not conflict-free at review")
    digest = mapping["sourceSha256"]
    if not isinstance(digest, str) or not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise RestorePlanError("invalid reviewed source digest")
    source_root = _canonical_existing(staging)
    raw = mapping["source"]
    if not isinstance(raw, str) or not raw or raw.startswith("/") or any(part in (".", "..") for part in raw.split("/")):
        raise RestorePlanError("invalid source path")
    source = _canonical_existing(source_root / raw)
    if source_root not in source.parents or _inspect_tree(source, allow_symlinks=True, require_copyable=True) != digest:
        raise RestorePlanError("source differs from reviewed content")
    target = Path(mapping["destination"])
    if not target.is_absolute() or str(target) != mapping["destination"] or target == Path("/"):
        raise RestorePlanError("invalid destination")
    parent = _canonical_existing(target.parent)
    if source_root == parent or source_root in parent.parents:
        raise RestorePlanError("destination cannot be inside staging")
    uid, gid = mapping["uid"], mapping["gid"]
    if type(uid) is not int or type(gid) is not int or min(uid, gid) < 0:
        raise RestorePlanError("explicit ownership is required")
    destination_fd = os.open(parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    source_parent_fd = None
    temporary = ".insta-nix-restore-" + uuid.uuid4().hex
    try:
        def check_parent():
            expected = mapping["destinationParent"]
            opened = os.fstat(destination_fd)
            current = _canonical_existing(target.parent).stat()
            if (not isinstance(expected, dict) or set(expected) != {"device", "inode"}
                    or (opened.st_dev, opened.st_ino) != (expected["device"], expected["inode"])
                    or (current.st_dev, current.st_ino) != (opened.st_dev, opened.st_ino)):
                raise RestorePlanError("reviewed destination parent changed")

        check_parent()
        source_parent_fd = os.open(source.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        info = os.stat(source.name, dir_fd=source_parent_fd, follow_symlinks=False)
        if stat.S_ISREG(info.st_mode):
            # The internal name is private to this operation, not the live target.
            source_fd = os.open(source.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=source_parent_fd)
            os.close(source_fd)
            # _copy_file uses one name on both sides; make a private directory
            # so the copied file keeps its source name until publication.
            os.mkdir(temporary, 0o700, dir_fd=destination_fd)
            temp_fd = _open_private_container(destination_fd, temporary)
            try:
                _copy_file(source_parent_fd, temp_fd, source.name, info, uid, gid)
                if _inspect_tree(source, allow_symlinks=True, require_copyable=True) != digest:
                    raise RestorePlanError("source changed after review")
                check_parent()
                candidate = {**mapping, "destination": str(parent / temporary / source.name)}
                if not matches_mapping(staging, candidate):
                    raise RestorePlanError("temporary restore differs from reviewed content")
                check_parent()
                _rename_noreplace_between(temp_fd, source.name, destination_fd, target.name)
                os.fsync(destination_fd)
            finally:
                os.close(temp_fd)
            _remove_empty_container_if_private(destination_fd, temporary)
        elif stat.S_ISDIR(info.st_mode):
            source_fd = os.open(source.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=source_parent_fd)
            temp_fd = None
            payload_fd = None
            try:
                opened = os.fstat(source_fd)
                if (opened.st_dev, opened.st_ino) != (info.st_dev, info.st_ino):
                    raise RestorePlanError("source directory changed while opening")
                os.mkdir(temporary, 0o700, dir_fd=destination_fd)
                temp_fd = _open_private_container(destination_fd, temporary)
                os.mkdir("payload", 0o700, dir_fd=temp_fd)
                payload_fd = os.open("payload", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=temp_fd)
                _copy_directory(source_fd, payload_fd, uid, gid)
                if _inspect_tree(source, allow_symlinks=True, require_copyable=True) != digest:
                    raise RestorePlanError("source changed after review")
                os.fchown(payload_fd, uid, gid)
                os.fchmod(payload_fd, stat.S_IMODE(opened.st_mode) & 0o777)
                os.fsync(payload_fd)
                check_parent()
                candidate = {**mapping, "destination": str(parent / temporary / "payload")}
                if not matches_mapping(staging, candidate):
                    raise RestorePlanError("temporary restore differs from reviewed content")
                check_parent()
                _rename_noreplace_between(temp_fd, "payload", destination_fd, target.name)
                os.fsync(destination_fd)
            finally:
                if payload_fd is not None:
                    os.close(payload_fd)
                if temp_fd is not None:
                    os.close(temp_fd)
                os.close(source_fd)
            _remove_empty_container_if_private(destination_fd, temporary)
        else:
            raise RestorePlanError("unsupported staged source")
    finally:
        if source_parent_fd is not None:
            os.close(source_parent_fd)
        os.close(destination_fd)


def _rename_noreplace_between(source_directory, source, destination_directory, destination):
    libc = ctypes.CDLL(None, use_errno=True)
    try:
        rename = libc.renameat2
    except AttributeError as exc:
        raise RestorePlanError("atomic no-replace rename is unavailable") from exc
    rename.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    if rename(source_directory, os.fsencode(source), destination_directory, os.fsencode(destination), 1) != 0:
        error = ctypes.get_errno()
        if error == errno.EEXIST:
            raise RestorePlanError("restore destination already exists")
        raise OSError(error, os.strerror(error))
