#!/usr/bin/env python3
"""Deployment contract fixtures never interact with a running system."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_contract as contract


class DeploymentContract(unittest.TestCase):
    def setUp(self):
        self.value = {"schema": 1, "revision": "a" * 40, "tag": "release-stable-fixture",
                      "manifestSha256": "b" * 64, "inventorySha256": "3" * 64, "trustAnchorSha256": "c" * 64,
                      "system": "/nix/store/" + "d" * 32 + "-nixos-system-fixture",
                      "knownGood": "/nix/store/" + "e" * 32 + "-nixos-system-fixture",
                      "hostIdentitySha256": "f" * 64, "backupRepositoryId": "1" * 64,
                      "backupMaxAgeSeconds": 3600, "minimumFreeBytes": 1024,
                      "recoveryPlanSha256": "2" * 64, "watchdogSeconds": 300, "healthPolicy": {"criticalUnits": ["sshd.service"], "requireDefaultRoute": True}}

    def test_digest_binds_inputs_and_rejects_unapproved_or_unbounded_values(self):
        digest = contract.digest(self.value)
        self.assertEqual(len(digest), 64)
        self.assertNotEqual(digest, contract.digest({**self.value, "watchdogSeconds": 301}))
        for change in ({"revision": "main"}, {"tag": "main"}, {"watchdogSeconds": 0},
                       {"watchdogSeconds": 3601}, {"backupMaxAgeSeconds": True},
                       {"knownGood": self.value["system"]}, {"manifestSha256": "short"},
                       {"extra": True}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                contract.validate({**self.value, **change})


if __name__ == "__main__":
    unittest.main()
