#!/usr/bin/env python3
"""Vault verification fixtures do not inspect or modify any host device."""

import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_vault as vault


class VaultVerification(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-vault-")
        self.inventory = Path(self.temp.name) / "inventory.json"
        self.inventory.write_text('{"schemaVersion":1}')
        self.digest = hashlib.sha256(self.inventory.read_bytes()).hexdigest()

    def tearDown(self):
        self.temp.cleanup()

    def test_pinned_inventory_and_read_only_checker_are_required(self):
        with mock.patch.object(vault.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run:
            self.assertTrue(vault.verify(str(self.inventory), self.digest, "/dev/disk/by-id/fixture", "serial"))
        self.assertIn("check-booted-disk", run.call_args.args[0])
        with mock.patch.object(vault.subprocess, "run", return_value=subprocess.CompletedProcess([], 1)):
            self.assertFalse(vault.verify(str(self.inventory), self.digest, "/dev/disk/by-id/fixture", "serial"))
        self.inventory.write_text("changed")
        with mock.patch.object(vault.subprocess, "run") as run:
            self.assertFalse(vault.verify(str(self.inventory), self.digest, "/dev/disk/by-id/fixture", "serial"))
            run.assert_not_called()

    def test_invalid_disk_or_unpinned_inventory_fails(self):
        with self.assertRaises(vault.state.StateError):
            vault.verify(str(self.inventory), self.digest, "/dev/sda", "serial")
        with self.assertRaises(vault.state.StateError):
            vault.read_inventory(str(self.inventory), "bad")


if __name__ == "__main__":
    unittest.main()
