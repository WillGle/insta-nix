#!/usr/bin/env python3
"""Restore prerequisites use synthetic identity and mocked read-only checks."""
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_restore_apply as apply


class LivePrerequisites(unittest.TestCase):
    def test_requires_matching_complete_records_and_fresh_checks(self):
        args = SimpleNamespace(state_dir="/fixture/state", expected_system="fixture",
                               transition_config=None, transition_sha256=None,
                               secret_manifest="/fixture/secrets", secret_checker="/fixture/checker",
                               inventory="/fixture/inventory", inventory_sha256="a" * 64,
                               disk_by_id="/fixture/disk", disk_serial="fixture")
        records = {name: {"status": "complete", "inputDigest": digest * 64}
                   for name, digest in (("base", "b"), ("secrets", "c"), ("vault", "d"))}
        with mock.patch.object(apply.state, "status", return_value={"tasks": records}), \
             mock.patch.object(apply.secrets, "manifest_bytes", return_value=b"fixture"), \
             mock.patch.object(apply.vault, "read_inventory"), \
             mock.patch.object(apply.base, "input_digest", return_value="b" * 64), \
             mock.patch.object(apply.secrets, "input_digest", return_value="c" * 64), \
             mock.patch.object(apply.vault, "input_digest", return_value="d" * 64), \
             mock.patch.object(apply.base, "verify", return_value=True), \
             mock.patch.object(apply.secrets, "verify", return_value=True), \
             mock.patch.object(apply.vault, "verify", return_value=True) as vault_check:
            self.assertTrue(apply.live_prerequisites(args))
            records["secrets"]["inputDigest"] = "e" * 64
            with self.assertRaises(apply.state.StateError):
                apply.live_prerequisites(args)
            records["secrets"]["inputDigest"] = "c" * 64
            vault_check.return_value = False
            with self.assertRaises(apply.state.StateError):
                apply.live_prerequisites(args)


if __name__ == "__main__":
    unittest.main()
