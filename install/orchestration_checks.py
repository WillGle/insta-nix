"""Read-only D04 preconditions. No mounts, writes, networking or disk mutation.

Successful checks must be repeated at the point of use; these functions do not
make a writable release directory immutable or authorize a destructive action.
"""

import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess

from orchestration_state import JournalError, validate_binding

REQUIRED_CHECKS = frozenset({
    "static-validation", "build-laptop-base", "build-laptop", "vm-storage",
    "vm-e2e", "vm-orchestration-storage", "vm-orchestration-system-first",
    "vm-orchestration-vault-first", "runtime-smoke", "tool-paths", "runtime-loading", "python-pip",
    "uv-version", "npm-version", "node-version", "node-execute",
    "native-extension", "rustc-version", "cargo-version", "rust-compile",
    "rust-execute", "cxx-compile", "cxx-execute", "restic-init",
    "restic-backup", "restic-check", "restic-snapshot-id", "restic-restore",
    "restic-byte-compare",
})
MANIFEST_FILES = frozenset({"closure.nar", "source.bundle", "release", "inventory.json"})
MANIFEST_LINE = re.compile(r"([0-9a-f]{64})  ([A-Za-z0-9.]+)\Z")
MAX_METADATA = 2 * 1024 * 1024


class CheckError(ValueError):
    """A mandatory release, inventory, or storage check failed."""


def _read_regular(path, limit):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_size > limit:
                raise CheckError("invalid metadata file")
            with os.fdopen(fd, "rb") as handle:
                fd = None
                data = handle.read(limit + 1)
            if len(data) > limit:
                raise CheckError("metadata file is too large")
            return data
        finally:
            if fd is not None:
                os.close(fd)
    except OSError as exc:
        raise CheckError("metadata file is unavailable or unsafe") from exc


def _unique_pairs(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise CheckError("duplicate metadata key")
        obj[key] = value
    return obj


def _json(data):
    try:
        return json.loads(data, object_pairs_hook=_unique_pairs)
    except (ValueError, UnicodeError) as exc:
        raise CheckError("malformed metadata") from exc


def _run(args):
    try:
        subprocess.run(args, check=True, stdin=subprocess.DEVNULL, timeout=600)
    except (OSError, subprocess.TimeoutExpired, subprocess.CalledProcessError) as exc:
        raise CheckError("required verification command failed") from exc


def _absolute_directory(path):
    candidate = Path(path)
    if not candidate.is_absolute() or not candidate.is_dir():
        raise CheckError("directory must exist and be absolute")
    if str(candidate.resolve(strict=True)) != str(candidate):
        raise CheckError("directory must not contain symlinks or traversal")
    return candidate


def _check_report(report, revision):
    if not isinstance(report, dict) or report.get("schema") != 1:
        raise CheckError("invalid validation report")
    if report.get("overall") != "pass" or report.get("commit") != revision:
        raise CheckError("validation is not for the selected passing revision")
    if report.get("architecture") != "x86_64-linux":
        raise CheckError("validation architecture mismatch")
    profiles = report.get("profiles")
    if not isinstance(profiles, list) or not all(profile in profiles for profile in ("laptop-base", "laptop")):
        raise CheckError("required profile validation is missing")
    checks = report.get("checks")
    if not isinstance(checks, list):
        raise CheckError("validation checks are missing")
    found = {}
    for check in checks:
        if not isinstance(check, dict) or not isinstance(check.get("id"), str):
            raise CheckError("malformed validation check")
        name = check["id"]
        if name in found:
            raise CheckError("duplicate validation check")
        found[name] = check
        if check.get("required") is True and check.get("status") != "pass":
            raise CheckError("required validation check failed")
    for name in REQUIRED_CHECKS:
        check = found.get(name, {})
        if check.get("required") is not True or check.get("status") != "pass":
            raise CheckError("required validation evidence missing: " + name)


def verify_release(binding, bundle_path, expected_inventory_path, trust_anchor,
                   trust_anchor_sha256, signer_identity, verifier):
    """Verify signed release and pin all identity and validation inputs.

    The external expected inventory file is an identity object, not a sidecar.
    Verification cannot replace caller checks against real devices. The verifier
    and trust anchor must be supplied from outside the untrusted bundle.
    """
    try:
        validate_binding(binding)
    except JournalError as exc:
        raise CheckError("invalid operation binding") from exc
    bundle = _absolute_directory(bundle_path)
    anchor = Path(trust_anchor)
    executable = Path(verifier)
    if (not anchor.is_absolute() or not executable.is_absolute()
            or not re.fullmatch(r"[0-9a-f]{64}", trust_anchor_sha256)
            or not re.fullmatch(r"[A-Za-z0-9._@+-]{1,128}", signer_identity)):
        raise CheckError("invalid external trust configuration")
    if (trust_anchor_sha256 != binding["trustAnchorSha256"]
            or signer_identity != binding["signerIdentity"]):
        raise CheckError("release trust differs from operation binding")
    try:
        external = (anchor.resolve(strict=True), executable.resolve(strict=True),
                    Path(expected_inventory_path).resolve(strict=True))
    except OSError as exc:
        raise CheckError("external trust input is unavailable") from exc
    if any(path == bundle or bundle in path.parents for path in external):
        raise CheckError("trust inputs and verifier must be outside the bundle")
    # Reject manifest paths, duplicates and extra entries before invoking
    # sha256sum in the existing verifier, including absolute and parent paths.
    manifest = _read_regular(bundle / "SHA256SUMS", MAX_METADATA)
    if hashlib.sha256(manifest).hexdigest() != binding["manifestSha256"]:
        raise CheckError("manifest digest differs from operation")
    try:
        lines = manifest.decode("ascii").splitlines()
    except UnicodeError as exc:
        raise CheckError("manifest is not ASCII") from exc
    entries = {}
    for line in lines:
        match = MANIFEST_LINE.fullmatch(line)
        if not match or match.group(2) in entries:
            raise CheckError("invalid manifest entry")
        entries[match.group(2)] = match.group(1)
    if set(entries) != MANIFEST_FILES:
        raise CheckError("manifest artifact set differs from release contract")
    inventory_bytes = _read_regular(bundle / "inventory.json", MAX_METADATA)
    if hashlib.sha256(inventory_bytes).hexdigest() != binding["inventorySha256"]:
        raise CheckError("inventory digest differs from operation")
    if hashlib.sha256(inventory_bytes).hexdigest() != entries["inventory.json"]:
        raise CheckError("inventory is not authenticated by manifest")
    inventory = _json(inventory_bytes)
    expected = _json(_read_regular(expected_inventory_path, MAX_METADATA))
    if not isinstance(inventory, dict) or not isinstance(expected, dict):
        raise CheckError("inventory metadata must be objects")
    identity = inventory.get("identity")
    if identity != expected or not isinstance(identity, dict):
        raise CheckError("inventory differs from independently approved identity")
    if (identity.get("osWholeDiskById") != binding["diskById"]
            or identity.get("osSerial") != binding["diskSerial"]
            or identity.get("architecture") != "x86_64-linux"):
        raise CheckError("disk identity differs from operation")
    metadata_bytes = _read_regular(bundle / "release.json", MAX_METADATA)
    report_bytes = _read_regular(bundle / "validation-report.json", MAX_METADATA)
    args = ["bash", str(executable), "--bundle", str(bundle), "--schema", "1", "--signed",
            "--trust-anchor", str(anchor), "--trust-anchor-sha256", trust_anchor_sha256,
            "--identity", signer_identity, "--manifest-digest", binding["manifestSha256"],
            "--expected-sha", binding["releaseSha"], "--expected-tag", binding["stableTag"],
            "--expected-profile", binding["profile"], "--expected-architecture", "x86_64-linux",
            "--expected-inventory", str(expected_inventory_path)]
    _run(args)
    # release.json is authenticated independently by the signed verifier.
    metadata = _json(metadata_bytes)
    disk_report = _json(report_bytes)
    if not isinstance(metadata, dict) or metadata.get("validationReport") != disk_report:
        raise CheckError("validation report differs from signed release metadata")
    _check_report(disk_report, binding["releaseSha"])
    # Catch an ordinary replacement during verification; callers must still use
    # a protected immutable staging directory and revalidate at point of use.
    if (_read_regular(bundle / "SHA256SUMS", MAX_METADATA) != manifest
            or _read_regular(bundle / "inventory.json", MAX_METADATA) != inventory_bytes
            or _read_regular(bundle / "release.json", MAX_METADATA) != metadata_bytes
            or _read_regular(bundle / "validation-report.json", MAX_METADATA) != report_bytes):
        raise CheckError("release changed during verification")
    return identity


def verify_storage(binding, bundle_path, journal_directory, inventory_script):
    """Check that both existing staging paths are physically outside target."""
    try:
        validate_binding(binding)
    except JournalError as exc:
        raise CheckError("invalid operation binding") from exc
    bundle = _absolute_directory(bundle_path)
    journal = _absolute_directory(journal_directory)
    script = Path(inventory_script)
    if not script.is_absolute():
        raise CheckError("inventory script must be absolute")
    inventory = bundle / "inventory.json"
    _run(["bash", str(script), "verify-sidecar", str(inventory)])
    for directory in (bundle, journal):
        _run(["bash", str(script), "check-staging", str(inventory), str(directory), binding["diskById"]])


def verify_booted_identity(binding, bundle_path, inventory_script):
    """Verify booted disk, root/ESP mounts and Vault against signed inventory."""
    try:
        validate_binding(binding)
    except JournalError as exc:
        raise CheckError("invalid operation binding") from exc
    bundle = _absolute_directory(bundle_path)
    script = Path(inventory_script)
    if not script.is_absolute():
        raise CheckError("inventory script must be absolute")
    _run(["bash", str(script), "check-booted-disk", binding["diskById"],
          binding["diskSerial"], str(bundle / "inventory.json")])

ESP_GUID = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
LINUX_GUID = "0fc63daf-8483-4772-8e79-3d69d8477de4"


def validate_partition_layout(layout, canonical_disk, identity):
    """Check a read-only lsblk JSON snapshot against the authenticated identity."""
    if not isinstance(layout, dict) or not isinstance(identity, dict):
        raise CheckError("invalid partition inspection")
    devices = layout.get("blockdevices")
    if not isinstance(devices, list) or len(devices) != 1 or not isinstance(devices[0], dict):
        raise CheckError("ambiguous target device")
    disk = devices[0]
    if disk.get("type") != "disk" or disk.get("path") != canonical_disk or disk.get("pttype") != "gpt":
        raise CheckError("target is not the expected GPT disk")
    children = disk.get("children")
    if not isinstance(children, list) or len(children) != 2:
        raise CheckError("target must have exactly two partitions")
    by_number = {}
    for item in children:
        if not isinstance(item, dict) or item.get("type") != "part" or item.get("children"):
            raise CheckError("unexpected partition descendants")
        number = item.get("partn")
        if type(number) is not int or number not in (1, 2) or number in by_number:
            raise CheckError("invalid or duplicate partition number")
        by_number[number] = item
    root_uuid, esp_uuid = identity.get("rootFsUuid"), identity.get("espFatVolumeUuid")
    if (not isinstance(root_uuid, str) or not isinstance(esp_uuid, str)
            or not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", root_uuid)
            or not re.fullmatch(r"[0-9a-fA-F]{4}-[0-9a-fA-F]{4}", esp_uuid)
            or root_uuid.lower() == esp_uuid.lower()):
        raise CheckError("invalid filesystem UUID bindings")
    for number, uuid_value, fs_type, part_type in (
        (1, esp_uuid, "vfat", ESP_GUID), (2, root_uuid, "ext4", LINUX_GUID)
    ):
        item = by_number[number]
        if (not isinstance(item.get("path"), str) or item["path"] == canonical_disk
                or item.get("fstype") != fs_type
                or not isinstance(item.get("uuid"), str)
                or item["uuid"].lower() != uuid_value.lower()
                or not isinstance(item.get("parttype"), str)
                or item["parttype"].lower() != part_type):
            raise CheckError("prepared partition differs from inventory")
    if by_number[1]["path"] == by_number[2]["path"]:
        raise CheckError("root and ESP must be distinct")
    return {"root": by_number[2]["path"], "esp": by_number[1]["path"]}


def verify_prepared(binding, identity, inventory_path, inventory_script):
    """Inspect prepared disk and protected Vault; never mount or alter either."""
    try:
        validate_binding(binding)
    except JournalError as exc:
        raise CheckError("invalid operation binding") from exc
    if (not isinstance(identity, dict) or identity.get("osWholeDiskById") != binding["diskById"]
            or identity.get("osSerial") != binding["diskSerial"]):
        raise CheckError("prepared disk identity mismatch")
    vault_uuid = identity.get("vaultFsUuid")
    if not isinstance(vault_uuid, str) or not re.fullmatch(
        r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", vault_uuid
    ):
        raise CheckError("invalid protected Vault UUID")
    script = Path(inventory_script)
    inventory = Path(inventory_path)
    if not script.is_absolute() or not inventory.is_absolute():
        raise CheckError("inventory paths must be absolute")
    # Existing checks cover identity, unmounted state, live media ancestry,
    # duplicate UUIDs, holders, swap and protected Vault identity.
    _run(["bash", str(script), "check-disk", binding["diskById"], binding["diskSerial"], vault_uuid, str(inventory)])
    _run(["bash", str(script), "verify-vault", str(inventory), binding["diskById"], vault_uuid])
    try:
        disk = str(Path(binding["diskById"]).resolve(strict=True))
        result = subprocess.run(["lsblk", "--json", "--paths", "--tree", "--output",
                                 "PATH,TYPE,PARTN,FSTYPE,UUID,PARTTYPE,PTTYPE", "--", disk],
                                check=True, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                timeout=30)
    except (OSError, subprocess.TimeoutExpired, subprocess.CalledProcessError) as exc:
        raise CheckError("cannot inspect partition layout") from exc
    if len(result.stdout) > MAX_METADATA:
        raise CheckError("partition inspection too large")
    layout = _json(result.stdout)
    result = validate_partition_layout(layout, disk, identity)
    # Detect ordinary identity changes between the inventory and layout checks.
    if str(Path(binding["diskById"]).resolve(strict=True)) != disk:
        raise CheckError("disk identity changed during inspection")
    return result


def validate_mount_snapshot(snapshot, expected):
    """Require exactly the intended root, ESP and Vault filesystem roots."""
    if not isinstance(snapshot, dict) or not isinstance(snapshot.get("filesystems"), list):
        raise CheckError("invalid mount snapshot")
    if not isinstance(expected, dict) or set(expected) != {"/mnt", "/mnt/boot", "/mnt/vault"}:
        raise CheckError("invalid expected mount bindings")
    observed = {}

    def collect(item):
        if not isinstance(item, dict) or not isinstance(item.get("target"), str):
            raise CheckError("invalid mount entry")
        target = item["target"]
        if target in observed:
            raise CheckError("duplicate or overmounted target")
        observed[target] = (item.get("maj:min"), item.get("fsroot"))
        children = item.get("children", [])
        if not isinstance(children, list):
            raise CheckError("invalid mount descendants")
        for child in children:
            collect(child)

    for filesystem in snapshot["filesystems"]:
        collect(filesystem)
    if set(observed) != set(expected):
        raise CheckError("missing or unexpected mount below target")
    if len(set(expected.values())) != len(expected):
        raise CheckError("target filesystems must be distinct")
    for target, device in expected.items():
        if not isinstance(device, str) or not re.fullmatch(r"[0-9]+:[0-9]+", device):
            raise CheckError("invalid expected device number")
        if observed[target] != (device, "/"):
            raise CheckError("wrong filesystem or non-root mount at " + target)


def validate_partial_mount_snapshot(snapshot, expected):
    """Reject every unexpected mount at or below /mnt during staged mounting."""
    if not isinstance(snapshot, dict) or not isinstance(snapshot.get("filesystems"), list):
        raise CheckError("invalid global mount snapshot")
    observed = {}
    for item in snapshot["filesystems"]:
        if not isinstance(item, dict) or not isinstance(item.get("target"), str):
            raise CheckError("invalid mount entry")
        target = item["target"]
        if target != "/mnt" and not target.startswith("/mnt/"):
            continue
        if target in observed:
            raise CheckError("overmounted target")
        observed[target] = (item.get("maj:min"), item.get("fsroot"))
    if set(observed) != set(expected) or len(set(expected.values())) != len(expected):
        raise CheckError("unexpected or missing staged mount")
    for target, device in expected.items():
        if not isinstance(device, str) or not re.fullmatch(r"[0-9]+:[0-9]+", device):
            raise CheckError("invalid expected device number")
        if observed[target] != (device, "/"):
            raise CheckError("wrong staged mount identity")


def inspect_partial_mounts(expected):
    snapshot = _json(_capture(["findmnt", "--json", "--list", "--output", "TARGET,MAJ:MIN,FSROOT"]))
    validate_partial_mount_snapshot(snapshot, expected)


def classify_mount_progress(snapshot, devices):
    """Identify only a verified prefix of root, ESP, then Vault mounts.

    This pure check does not establish disk ancestry or approve any mount; the
    caller must independently inspect the authenticated device identities.
    """
    paths = ("/mnt", "/mnt/boot", "/mnt/vault")
    if not isinstance(devices, dict) or set(devices) != set(paths):
        raise CheckError("invalid mount device map")
    if not isinstance(snapshot, dict) or not isinstance(snapshot.get("filesystems"), list):
        raise CheckError("invalid global mount snapshot")
    mounted = []
    for item in snapshot["filesystems"]:
        if not isinstance(item, dict) or not isinstance(item.get("target"), str):
            raise CheckError("invalid mount entry")
        target = item["target"]
        if target == "/mnt" or target.startswith("/mnt/"):
            mounted.append(target)
    if len(mounted) != len(set(mounted)):
        raise CheckError("duplicate or overmounted target")
    prefix = paths[:len(mounted)]
    if len(mounted) > len(paths) or set(mounted) != set(prefix):
        raise CheckError("unexpected or nonsequential mount")
    expected = {path: devices[path] for path in prefix}
    validate_partial_mount_snapshot(snapshot, expected)
    if len(set(devices.values())) != len(paths):
        raise CheckError("mount devices are not distinct")
    return len(prefix)


def make_empty_mountpoint(parent, name):
    """Create or open an empty, non-symlink child of a verified mount root."""
    if name not in ("boot", "vault"):
        raise CheckError("invalid mountpoint name")
    fd = os.open(parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    child = None
    try:
        try:
            os.mkdir(name, 0o755, dir_fd=fd)
        except FileExistsError:
            pass
        child = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
        if os.listdir(child):
            raise CheckError("mountpoint directory is not empty")
    except OSError as exc:
        raise CheckError("mountpoint is unavailable or unsafe") from exc
    finally:
        if child is not None:
            os.close(child)
        os.close(fd)


def _device_number(path):
    try:
        info = os.stat(path)
    except OSError as exc:
        raise CheckError("expected filesystem is unavailable") from exc
    if not stat.S_ISBLK(info.st_mode):
        raise CheckError("expected filesystem is not a block device")
    return "{}:{}".format(os.major(info.st_rdev), os.minor(info.st_rdev))


def _capture(args):
    try:
        result = subprocess.run(args, check=True, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, timeout=30)
    except (OSError, subprocess.TimeoutExpired, subprocess.CalledProcessError) as exc:
        raise CheckError("required read-only inspection failed") from exc
    if len(result.stdout) > MAX_METADATA:
        raise CheckError("inspection output is too large")
    return result.stdout


def verify_mounts(binding, identity, inventory_path, inventory_script):
    """Inspect existing mounts and ancestry without creating or changing them."""
    try:
        validate_binding(binding)
    except JournalError as exc:
        raise CheckError("invalid operation binding") from exc
    if (not isinstance(identity, dict) or identity.get("osWholeDiskById") != binding["diskById"]
            or identity.get("osSerial") != binding["diskSerial"]):
        raise CheckError("mounted disk identity mismatch")
    root_uuid = identity.get("rootFsUuid")
    esp_uuid = identity.get("espFatVolumeUuid")
    vault_uuid = identity.get("vaultFsUuid")
    if (not isinstance(root_uuid, str)
            or not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", root_uuid)
            or not isinstance(esp_uuid, str) or not re.fullmatch(r"[0-9a-fA-F]{4}-[0-9a-fA-F]{4}", esp_uuid)
            or not isinstance(vault_uuid, str)
            or not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", vault_uuid)):
        raise CheckError("invalid mount UUIDs")
    inventory, script = Path(inventory_path), Path(inventory_script)
    if not inventory.is_absolute() or not script.is_absolute():
        raise CheckError("inventory paths must be absolute")
    for path in ("/mnt", "/mnt/boot", "/mnt/vault", "/mnt/etc", "/mnt/nix"):
        if os.path.islink(path):
            raise CheckError("symlink in target path")
    _run(["bash", str(script), "check-mounted-disk", binding["diskById"],
          binding["diskSerial"], vault_uuid, str(inventory)])
    _run(["bash", str(script), "verify-vault", str(inventory), binding["diskById"], vault_uuid])
    paths = {"/mnt": "/dev/disk/by-uuid/" + root_uuid,
             "/mnt/boot": "/dev/disk/by-uuid/" + esp_uuid,
             "/mnt/vault": "/dev/disk/by-uuid/" + vault_uuid}
    target_disk = Path(binding["diskById"]).resolve(strict=True)
    layout = _json(_capture(["lsblk", "--json", "--paths", "--tree", "--output",
                             "PATH,TYPE,PARTN,FSTYPE,UUID,PARTTYPE,PTTYPE", "--", str(target_disk)]))
    validate_partition_layout(layout, str(target_disk), identity)
    for device in (paths["/mnt"], paths["/mnt/boot"]):
        parent = _capture(["lsblk", "--noheadings", "--nodeps", "--output", "PKNAME", "--", device])
        try:
            parent_name = parent.decode("ascii").strip()
        except UnicodeError as exc:
            raise CheckError("invalid partition parent") from exc
        if not parent_name or parent_name != target_disk.name:
            raise CheckError("root or ESP is not on target disk")
    expected = {mountpoint: _device_number(device) for mountpoint, device in paths.items()}
    snapshot = _json(_capture(["findmnt", "--json", "--list", "--submounts", "--mountpoint", "/mnt",
                                "--output", "TARGET,MAJ:MIN,FSROOT"]))
    validate_mount_snapshot(snapshot, expected)
    if Path(binding["diskById"]).resolve(strict=True) != target_disk:
        raise CheckError("target disk changed during inspection")
    return expected


def inspect_mount_progress(binding, identity, inventory_path, inventory_script):
    """Read-only revalidation of a safely resumable prefix of target mounts."""
    try:
        validate_binding(binding)
    except JournalError as exc:
        raise CheckError("invalid operation binding") from exc
    if (not isinstance(identity, dict) or identity.get("osWholeDiskById") != binding["diskById"]
            or identity.get("osSerial") != binding["diskSerial"]):
        raise CheckError("mounted disk identity mismatch")
    root_uuid, esp_uuid, vault_uuid = (identity.get("rootFsUuid"), identity.get("espFatVolumeUuid"),
                                       identity.get("vaultFsUuid"))
    uuid = r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"
    if (not isinstance(root_uuid, str) or not re.fullmatch(uuid, root_uuid)
            or not isinstance(esp_uuid, str) or not re.fullmatch(r"[0-9a-fA-F]{4}-[0-9a-fA-F]{4}", esp_uuid)
            or not isinstance(vault_uuid, str) or not re.fullmatch(uuid, vault_uuid)):
        raise CheckError("invalid filesystem UUIDs")
    inventory, script = Path(inventory_path), Path(inventory_script)
    if not inventory.is_absolute() or not script.is_absolute():
        raise CheckError("inventory paths must be absolute")
    for path in ("/mnt", "/mnt/boot", "/mnt/vault"):
        if os.path.islink(path):
            raise CheckError("symlink in target path")
    disk = str(Path(binding["diskById"]).resolve(strict=True))
    _run(["bash", str(script), "check-mounted-disk", binding["diskById"],
          binding["diskSerial"], vault_uuid, str(inventory)])
    _run(["bash", str(script), "verify-vault", str(inventory), binding["diskById"], vault_uuid])
    layout = _json(_capture(["lsblk", "--json", "--paths", "--tree", "--output",
                             "PATH,TYPE,PARTN,FSTYPE,UUID,PARTTYPE,PTTYPE", "--", disk]))
    partitions = validate_partition_layout(layout, disk, identity)
    paths = {"/mnt": "/dev/disk/by-uuid/" + root_uuid,
             "/mnt/boot": "/dev/disk/by-uuid/" + esp_uuid,
             "/mnt/vault": "/dev/disk/by-uuid/" + vault_uuid}
    if (str(Path(paths["/mnt"]).resolve(strict=True)) != partitions["root"]
            or str(Path(paths["/mnt/boot"]).resolve(strict=True)) != partitions["esp"]):
        raise CheckError("partition aliases changed")
    devices = {target: _device_number(path) for target, path in paths.items()}
    snapshot = _json(_capture(["findmnt", "--json", "--list", "--output", "TARGET,MAJ:MIN,FSROOT"]))
    progress = classify_mount_progress(snapshot, devices)
    if progress == 0:
        # The mounted-disk check permits mounted descendants; use the stricter
        # unmounted check before starting a fresh mount sequence.
        verify_prepared(binding, identity, str(inventory), str(script))
    if str(Path(binding["diskById"]).resolve(strict=True)) != disk:
        raise CheckError("disk identity changed during inspection")
    return progress, paths, devices


def boot_entry_targets(entry, system):
    """Accept exactly one init argument on exactly one loader options line."""
    options = []
    for line in entry.splitlines():
        fields = line.split()
        if fields and fields[0] == b"options":
            options.append(fields[1:])
    if len(options) != 1:
        return False
    init = [field for field in options[0] if field.startswith(b"init=")]
    return init == [("init=" + system + "/init").encode("ascii")]


def verify_closure(system):
    """Verify content hashes for the complete registered target closure."""
    try:
        paths = _capture(["nix-store", "--store", "/mnt", "--query", "--requisites", system]).decode("ascii").splitlines()
    except UnicodeError as exc:
        raise CheckError("invalid closure path listing") from exc
    if (not paths or system not in paths or len(paths) != len(set(paths))
            or any(not re.fullmatch(r"/nix/store/[a-z0-9]{32}-[^/\s]+", path) for path in paths)):
        raise CheckError("invalid closure path listing")
    # Bound argv size even for an unusually large closure.
    for start in range(0, len(paths), 128):
        _run(["nix-store", "--store", "/mnt", "--verify-path", *paths[start:start + 128]])


def verify_installed(binding, identity, bundle_path, inventory_script):
    """Reinspect mount, closure, checkout and boot-entry postconditions."""
    bundle = _absolute_directory(bundle_path)
    inventory = bundle / "inventory.json"
    verify_mounts(binding, identity, str(inventory), inventory_script)
    metadata = _read_regular(bundle / "release", MAX_METADATA).decode("utf-8").splitlines()
    if (len(metadata) != 6 or metadata[0] != binding["releaseSha"]
            or metadata[1] != binding["profile"]
            or not re.fullmatch(r"/nix/store/[a-z0-9]{32}-nixos-system-[^/\s]+", metadata[2])):
        raise CheckError("release metadata does not match operation")
    system = metadata[2]
    checkout = Path("/mnt/etc/nixos")
    for path in (checkout, checkout.parent, Path("/mnt/boot/EFI"),
                 Path("/mnt/boot/EFI/systemd"), Path("/mnt/boot/loader"),
                 Path("/mnt/boot/loader/entries")):
        if path.is_symlink() or not path.is_dir():
            raise CheckError("installed checkout or boot path is unavailable or unsafe")
    head = _capture(["git", "-C", str(checkout), "rev-parse", "HEAD"]).decode("ascii").strip()
    status = _capture(["git", "-C", str(checkout), "status", "--porcelain"])
    if head != binding["releaseSha"] or status.strip():
        raise CheckError("installed checkout is not the clean release revision")
    verify_closure(system)
    bootloader = Path("/mnt/boot/EFI/systemd/systemd-bootx64.efi")
    if not _read_regular(bootloader, 32 * 1024 * 1024):
        raise CheckError("systemd-boot executable is empty")
    entries = list(Path("/mnt/boot/loader/entries").glob("nixos-generation-*.conf"))
    if not entries or len(entries) > 512:
        raise CheckError("no unambiguous NixOS boot entries")
    if not any(boot_entry_targets(_read_regular(entry, 1024 * 1024), system) for entry in entries):
        raise CheckError("no boot entry targets the installed release")
    verify_mounts(binding, identity, str(inventory), inventory_script)
    return system
