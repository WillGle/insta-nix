"""D04 strict, bounded reconnect and boot verification; no reboot is issued."""

import hashlib
import ipaddress
import os
from pathlib import Path, PurePosixPath
import re
import shlex
import stat
import subprocess
import time


class RemoteError(ValueError):
    """Reconnect, host identity or boot verification failed."""


HOSTNAME = re.compile(r"(?=.{1,253}\Z)[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?\Z")
USER = re.compile(r"[a-z_][a-z0-9_-]{0,31}\Z")
DIGEST = re.compile(r"[0-9a-f]{64}\Z")
REMOTE_PATH = re.compile(r"/[A-Za-z0-9._/-]+\Z")

# Positional parameters are generated from validated values, not arbitrary
# commands. The script never reads or prints credentials.
REMOTE_VERIFY = b'''set -eu
printf '%s  %s/inventory.json\\n' "$3" "$1" | sha256sum --check --status
test "$(git -c safe.directory=/etc/nixos -C /etc/nixos rev-parse HEAD)" = "$6"
checkout_status=$(git -c safe.directory=/etc/nixos -C /etc/nixos status --porcelain --untracked-files=all)
test -z "$checkout_status"
bash /etc/nixos/install.sh "$1" "$2" --verify
bash /etc/nixos/install/inventory.sh check-booted-disk "$4" "$5" "$1/inventory.json"
failed=$(systemctl --failed --no-legend --plain --no-pager)
if [ -n "$failed" ]; then
  printf '%s\\n' 'failed system units present' >&2
  exit 1
fi
'''


def validate_target(host, user, port, remote_bundle, manifest_sha256, timeout):
    if not isinstance(host, str) or not host or host.startswith("-"):
        raise RemoteError("invalid target host")
    try:
        ipaddress.ip_address(host)
    except ValueError:
        if not HOSTNAME.fullmatch(host) or ".." in host:
            raise RemoteError("invalid target host")
    if not isinstance(user, str) or not USER.fullmatch(user):
        raise RemoteError("invalid target user")
    if type(port) is not int or not 1 <= port <= 65535:
        raise RemoteError("invalid SSH port")
    if (not isinstance(remote_bundle, str) or not REMOTE_PATH.fullmatch(remote_bundle)
            or str(PurePosixPath(remote_bundle)) != remote_bundle
            or any(part in (".", "..") for part in remote_bundle.split("/"))):
        raise RemoteError("invalid remote release metadata path")
    if not isinstance(manifest_sha256, str) or not DIGEST.fullmatch(manifest_sha256):
        raise RemoteError("invalid manifest digest")
    if type(timeout) is not int or not 1 <= timeout <= 1800:
        raise RemoteError("invalid reconnect timeout")


def validate_known_hosts(path, expected_sha256):
    """Pin an owner-provided host-key file before using strict SSH checking."""
    if not isinstance(expected_sha256, str) or not DIGEST.fullmatch(expected_sha256):
        raise RemoteError("invalid known-hosts digest")
    path = Path(path)
    if (not path.is_absolute() or not REMOTE_PATH.fullmatch(str(path))
            or str(path.resolve(strict=True)) != str(path)):
        raise RemoteError("known-hosts path must be absolute without symlinks")
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_size > 1024 * 1024
                or info.st_mode & (stat.S_IWGRP | stat.S_IWOTH)):
            raise RemoteError("unsafe known-hosts file")
        with os.fdopen(fd, "rb") as handle:
            fd = None
            data = handle.read(1024 * 1024 + 1)
        if len(data) > 1024 * 1024 or hashlib.sha256(data).hexdigest() != expected_sha256:
            raise RemoteError("known-hosts digest mismatch")
    finally:
        if fd is not None:
            os.close(fd)
    return str(path)


def reconnect_and_verify(*, host, user, port, remote_bundle, manifest_sha256,
                         inventory_sha256, disk_by_id, disk_serial, release_sha,
                         known_hosts, known_hosts_sha256, timeout):
    """Verify a booted base over strict SSH after an owner-operated reboot.

    Caller binds these parameters to the operation and authorizes reconnect;
    this helper neither requests nor performs a reboot. Known-hosts data must
    be supplied independently of the target. Failures never disable checking.
    """
    validate_target(host, user, port, remote_bundle, manifest_sha256, timeout)
    if (not isinstance(inventory_sha256, str) or not DIGEST.fullmatch(inventory_sha256)
            or not isinstance(release_sha, str) or not re.fullmatch(r"[0-9a-f]{40}", release_sha)
            or not isinstance(disk_by_id, str)
            or not re.fullmatch(r"/dev/disk/by-id/[A-Za-z0-9._:+-]+", disk_by_id)
            or not isinstance(disk_serial, str) or not disk_serial or len(disk_serial) > 256
            or any(ord(char) < 32 or ord(char) == 127 for char in disk_serial)):
        raise RemoteError("invalid remote disk identity")
    known_hosts = validate_known_hosts(known_hosts, known_hosts_sha256)
    destination = host
    remote_command = "bash -s -- " + " ".join(shlex.quote(value) for value in
        (remote_bundle, manifest_sha256, inventory_sha256, disk_by_id, disk_serial, release_sha))
    command = ["ssh", "-F", "/dev/null", "-S", "none", "-o", "BatchMode=yes",
               "-o", "StrictHostKeyChecking=yes", "-o", "UserKnownHostsFile=" + known_hosts,
               "-o", "GlobalKnownHostsFile=/dev/null", "-o", "PasswordAuthentication=no",
               "-o", "KbdInteractiveAuthentication=no", "-o", "ForwardAgent=no",
               "-o", "ClearAllForwardings=yes", "-o", "ConnectionAttempts=1",
               "-o", "ConnectTimeout=5", "-o", "RequestTTY=no", "-l", user,
               "-p", str(port), "--", destination, remote_command]
    deadline = time.monotonic() + timeout
    environment = {"PATH": os.environ.get("PATH", "/run/current-system/sw/bin:/usr/bin:/bin"), "LC_ALL": "C"}
    if "SSH_AUTH_SOCK" in os.environ:
        environment["SSH_AUTH_SOCK"] = os.environ["SSH_AUTH_SOCK"]
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise RemoteError("reconnect timed out; use the recovery console")
        # Re-read the host-key pin each attempt; never silently accept changes.
        validate_known_hosts(known_hosts, known_hosts_sha256)
        try:
            result = subprocess.run(command, input=REMOTE_VERIFY, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, timeout=min(15, remaining), env=environment)
        except subprocess.TimeoutExpired:
            result = None
        except OSError as exc:
            raise RemoteError("SSH client unavailable") from exc
        if result is not None:
            if result.returncode == 0:
                return
            diagnostic = result.stderr.lower()
            if (b"host key verification failed" in diagnostic or b"remote host identification has changed" in diagnostic
                    or b"no matching host key" in diagnostic):
                raise RemoteError("SSH host identity verification failed; use the recovery console")
            if b"permission denied" in diagnostic:
                raise RemoteError("SSH authentication failed; use the recovery console")
            if result.returncode != 255:
                raise RemoteError("boot verification failed; use the recovery console")
        remaining = deadline - time.monotonic()
        if remaining > 0:
            time.sleep(min(2, remaining))
