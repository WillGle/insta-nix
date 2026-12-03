#!/usr/bin/env python3
"""Read-only D04 validation fixtures; never access host disks or secrets."""
import hashlib
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "install"))
spec = importlib.util.spec_from_file_location("orchestration_checks", root / "install/orchestration_checks.py")
checks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checks)


def report():
    return {"schema": 1, "overall": "pass", "commit": "a" * 40,
            "architecture": "x86_64-linux", "profiles": ["laptop-base", "laptop"],
            "checks": [{"id": name, "required": True, "status": "pass"}
                       for name in sorted(checks.REQUIRED_CHECKS)]}


class Evidence(unittest.TestCase):
    def test_closure_verification_checks_each_registered_path_and_rejects_invalid_list(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        dependency = "/nix/store/" + "b" * 32 + "-fixture-dependency"
        with mock.patch.object(checks, "_capture", return_value=(system + "\n" + dependency + "\n").encode()), \
             mock.patch.object(checks, "_run") as run:
            checks.verify_closure(system)
        run.assert_called_once_with(["nix-store", "--store", "/mnt", "--verify-path", system, dependency])
        for listing in (b"", (dependency + "\n").encode(), (system + "\n/other/path\n").encode()):
            with self.subTest(listing=listing), mock.patch.object(checks, "_capture", return_value=listing), \
                 mock.patch.object(checks, "_run") as run:
                with self.assertRaises(checks.CheckError):
                    checks.verify_closure(system)
                run.assert_not_called()
        with mock.patch.object(checks, "_capture", return_value=(system + "\n" + dependency + "\n").encode()), \
             mock.patch.object(checks, "_run", side_effect=checks.CheckError("corrupt store path")):
            with self.assertRaises(checks.CheckError):
                checks.verify_closure(system)

    def test_boot_entry_requires_exact_unambiguous_init_option(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        option = ("init=" + system + "/init").encode()
        self.assertTrue(checks.boot_entry_targets(b"title NixOS\noptions quiet " + option + b"\n", system))
        for entry in (
            b"options " + option + b"-other\n",
            b"# options " + option + b"\noptions quiet\n",
            b"title " + option + b"\noptions quiet\n",
            b"options " + option + b" init=/other/init\n",
            b"options " + option + b"\noptions init=/other/init\n",
        ):
            with self.subTest(entry=entry):
                self.assertFalse(checks.boot_entry_targets(entry, system))

    def test_mount_snapshot_rejects_extra_overmount_and_wrong_identity(self):
        expected = {"/mnt": "8:1", "/mnt/boot": "8:2", "/mnt/vault": "9:1"}
        entries = [{"target": path, "maj:min": device, "fsroot": "/"}
                   for path, device in expected.items()]
        checks.validate_mount_snapshot({"filesystems": entries}, expected)
        for changed in (
            entries + [{"target": "/mnt/extra", "maj:min": "8:3", "fsroot": "/"}],
            entries + [entries[0]],
            [{**entries[0], "maj:min": "8:9"}, *entries[1:]],
            [{**entries[0], "fsroot": "/subdir"}, *entries[1:]],
            entries[:-1],
        ):
            with self.subTest(entries=changed), self.assertRaises(checks.CheckError):
                checks.validate_mount_snapshot({"filesystems": changed}, expected)

    def test_partial_mounts_reject_unexpected_and_duplicate_targets(self):
        root = {"target": "/mnt", "maj:min": "8:1", "fsroot": "/"}
        unrelated = {"target": "/", "maj:min": "1:1", "fsroot": "/"}
        checks.validate_partial_mount_snapshot({"filesystems": [unrelated, root]}, {"/mnt": "8:1"})
        with self.assertRaises(checks.CheckError):
            checks.validate_partial_mount_snapshot({"filesystems": [root, root]}, {"/mnt": "8:1"})
        with self.assertRaises(checks.CheckError):
            checks.validate_partial_mount_snapshot({"filesystems": [root, {"target": "/mnt/extra"}]}, {"/mnt": "8:1"})
        with self.assertRaises(checks.CheckError):
            checks.validate_partial_mount_snapshot({"filesystems": [root]}, {})

    def test_mount_progress_accepts_only_matching_sequential_prefixes(self):
        devices = {"/mnt": "8:1", "/mnt/boot": "8:2", "/mnt/vault": "9:1"}
        entries = [{"target": path, "maj:min": device, "fsroot": "/"}
                   for path, device in devices.items()]
        for count in range(4):
            with self.subTest(count=count):
                self.assertEqual(checks.classify_mount_progress({"filesystems": entries[:count]}, devices), count)
        for bad in ([entries[1]], [entries[0], entries[2]], entries + [entries[0]],
                    [{**entries[0], "maj:min": "8:9"}], [{**entries[0], "fsroot": "/subdir"}]):
            with self.subTest(entries=bad), self.assertRaises(checks.CheckError):
                checks.classify_mount_progress({"filesystems": bad}, devices)

    def test_prepared_layout_rejects_wrong_disk_uuid_and_extra_partition(self):
        identity = {"rootFsUuid": "11111111-2222-3333-4444-555555555555",
                    "espFatVolumeUuid": "AAAA-BBBB"}
        esp = {"path": "/dev/fixture1", "type": "part", "partn": 1,
               "fstype": "vfat", "uuid": "aaaa-bbbb", "parttype": checks.ESP_GUID}
        root = {"path": "/dev/fixture2", "type": "part", "partn": 2,
                "fstype": "ext4", "uuid": identity["rootFsUuid"], "parttype": checks.LINUX_GUID}
        disk = {"path": "/dev/fixture", "type": "disk", "pttype": "gpt", "children": [esp, root]}
        layout = {"blockdevices": [disk]}
        self.assertEqual(checks.validate_partition_layout(layout, "/dev/fixture", identity),
                         {"root": "/dev/fixture2", "esp": "/dev/fixture1"})
        with self.assertRaises(checks.CheckError):
            checks.validate_partition_layout(layout, "/dev/other", identity)
        with self.assertRaises(checks.CheckError):
            checks.validate_partition_layout({"blockdevices": [{**disk, "children": [esp, root, root]}]},
                                             "/dev/fixture", identity)
        with self.assertRaises(checks.CheckError):
            checks.validate_partition_layout({"blockdevices": [{**disk, "children": [esp, {**root, "uuid": "wrong"}]}]},
                                             "/dev/fixture", identity)
        with self.assertRaises(checks.CheckError):
            checks.validate_partition_layout({"blockdevices": [{**disk, "pttype": "dos"}]},
                                             "/dev/fixture", identity)

    def test_report_requires_all_unique_successful_checks(self):
        valid = report()
        checks._check_report(valid, "a" * 40)
        with self.assertRaises(checks.CheckError):
            checks._check_report({**valid, "checks": []}, "a" * 40)
        with self.assertRaises(checks.CheckError):
            checks._check_report({**valid, "checks": valid["checks"] + [valid["checks"][0]]}, "a" * 40)
        with self.assertRaises(checks.CheckError):
            checks._check_report({**valid, "profiles": "laptop-base"}, "a" * 40)
        with self.assertRaises(checks.CheckError):
            checks._check_report({**valid, "profiles": ["laptop-base"]}, "a" * 40)
        with self.assertRaises(checks.CheckError):
            checks._check_report(valid, "b" * 40)

    def test_storage_checks_both_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            bundle = base / "bundle"
            journal = base / "journal"
            bundle.mkdir()
            journal.mkdir()
            binding = {"releaseSha": "a" * 40, "stableTag": "stable-fixture",
                       "manifestSha256": "b" * 64, "inventorySha256": "c" * 64,
                       "diskById": "/dev/disk/by-id/fixture", "diskSerial": "fixture",
                       "profile": "laptop-base", "backupApproval": "fixture-approved",
                       "sshHost": "fixture-host", "sshUser": "operator", "sshPort": 2222,
                       "knownHostsSha256": "d" * 64, "remoteBundle": "/var/lib/release", "reconnectTimeout": 300,
                       "trustAnchorSha256": "e" * 64, "signerIdentity": "fixture"}
            with mock.patch.object(checks, "_run") as run:
                checks.verify_storage(binding, str(bundle), str(journal), "/fixture/inventory.sh")
                self.assertEqual(run.call_count, 3)
                self.assertIn(str(bundle), run.call_args_list[1].args[0])
                self.assertIn(str(journal), run.call_args_list[2].args[0])
                self.assertIn(binding["diskById"], run.call_args_list[2].args[0])

    def test_manifest_path_injection_rejected_before_verifier(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            bundle = base / "bundle"
            bundle.mkdir()
            anchor, verifier, identity = (base / name for name in ("anchor", "verifier", "identity"))
            for path in (anchor, verifier, identity):
                path.write_text("{}")
            manifest = ("d" * 64 + "  ../outside\n").encode()
            (bundle / "SHA256SUMS").write_bytes(manifest)
            binding = {"releaseSha": "a" * 40, "stableTag": "stable-fixture",
                       "manifestSha256": hashlib.sha256(manifest).hexdigest(),
                       "inventorySha256": "c" * 64, "diskById": "/dev/disk/by-id/fixture",
                       "diskSerial": "fixture", "profile": "laptop-base",
                       "backupApproval": "fixture-approved", "sshHost": "fixture-host",
                       "sshUser": "operator", "sshPort": 2222, "knownHostsSha256": "d" * 64,
                       "remoteBundle": "/var/lib/release", "reconnectTimeout": 300,
                       "trustAnchorSha256": "d" * 64, "signerIdentity": "fixture"}
            with mock.patch.object(checks, "_run") as run:
                with self.assertRaises(checks.CheckError):
                    checks.verify_release(binding, str(bundle), str(identity), str(anchor),
                                          "d" * 64, "fixture", str(verifier))
                run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
