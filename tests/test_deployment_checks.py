#!/usr/bin/env python3
"""Deployment evidence tests use synthetic metadata and mocked Nix output."""
import datetime
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_checks as checks


class DeploymentChecks(unittest.TestCase):
    def test_boot_entry_targets_known_good_without_following_symlinks(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        with tempfile.TemporaryDirectory(prefix="e02-boot-") as directory:
            root = Path(directory)
            (root / "EFI/systemd").mkdir(parents=True)
            (root / "loader/entries").mkdir(parents=True)
            (root / "EFI/systemd/systemd-bootx64.efi").write_bytes(b"fixture")
            entry = root / "loader/entries/nixos-generation-1.conf"
            entry.write_text("options init=" + system + "/init\n")
            self.assertTrue(checks.boot_entry_present(system, boot_root=root))
            entry.write_text("options init=/nix/store/other/init\n")
            self.assertFalse(checks.boot_entry_present(system, boot_root=root))
            entry.unlink()
            entry.symlink_to(root / "EFI/systemd/systemd-bootx64.efi")
            self.assertFalse(checks.boot_entry_present(system, boot_root=root))

    def test_backup_requires_recent_success_for_exact_repository(self):
        now = datetime.datetime(2026, 12, 4, tzinfo=datetime.timezone.utc)
        report = {"schema": 1, "result": "success", "exit_code": 0,
                  "backend": {"repository_id": "a" * 64}, "last_success": "2026-12-03T23:30:00Z",
                  "last_success_snapshot": "b" * 64}
        self.assertTrue(checks.backup_fresh(report, "a" * 64, 3600, now))
        self.assertFalse(checks.backup_fresh(report, "c" * 64, 3600, now))
        self.assertFalse(checks.backup_fresh(report, "a" * 64, 60, now))
        self.assertFalse(checks.backup_fresh({**report, "result": "failure"}, "a" * 64, 3600, now))
        self.assertFalse(checks.backup_fresh({**report, "last_success": "2026-12-05T00:00:00Z"}, "a" * 64, 3600, now))

    def test_gc_root_requires_root_owned_link_confirmed_by_nix(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        root = "/nix/var/nix/gcroots/insta-nix/known-good"
        parent = mock.Mock(st_mode=0o40755, st_uid=0)
        link = mock.Mock(st_mode=0o120777, st_uid=0)
        with mock.patch.object(Path, "lstat", side_effect=[parent, link, parent, link]), \
             mock.patch.object(checks.os.path, "realpath", return_value=system), \
             mock.patch.object(checks.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, (root + " -> " + system + "\n").encode())) as run:
            self.assertTrue(checks.gc_root_protects(system, root))
            run.return_value = subprocess.CompletedProcess([], 0, b"")
            self.assertFalse(checks.gc_root_protects(system, root))
        with self.assertRaises(ValueError):
            checks.gc_root_protects(system, "/tmp/known-good")


if __name__ == "__main__":
    unittest.main()
