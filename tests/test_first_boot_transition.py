#!/usr/bin/env python3
"""Transition fixtures use synthetic signed-release verification only."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_deployment as deployment
import first_boot_transition as transition


class ApprovedTransition(unittest.TestCase):
    def test_requires_pinned_configuration_and_matching_verified_release(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        config = {"bundle": "/fixture/release", "manifest_digest": "b" * 64,
                  "trust_anchor": "/fixture/anchor", "trust_anchor_digest": "c" * 64,
                  "identity": "fixture", "revision": "d" * 40, "tag": "fixture",
                  "profile": "laptop", "expected_inventory_digest": "e" * 64, "expected_system": system}
        with tempfile.TemporaryDirectory(prefix="d05-transition-") as directory:
            path = Path(directory) / "transition.json"
            content = json.dumps(config).encode()
            path.write_bytes(content)
            digest = hashlib.sha256(content).hexdigest()
            with mock.patch.object(deployment, "verify", return_value=True) as signed:
                self.assertTrue(transition.verify(str(path), digest, system))
                self.assertFalse(transition.verify(str(path), digest, "/nix/store/other"))
                signed.return_value = False
                self.assertFalse(transition.verify(str(path), digest, system))
                with self.assertRaises(transition.state.StateError):
                    transition.verify(str(path), "0" * 64, system)


if __name__ == "__main__":
    unittest.main()
