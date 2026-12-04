#!/usr/bin/env python3
"""Base health tests use mocked doctor output and never inspect a real host."""

import json
import subprocess
from pathlib import Path
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_base as base
import first_boot_transition as transition


class BaseVerification(unittest.TestCase):
    def setUp(self):
        self.system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        self.report = {"schema": 1, "profile": "laptop-base", "status": "pass",
                       "checks": [{"name": name, "required": True, "status": "pass"}
                                  for name in sorted(base.REQUIRED)]}

    def check(self, report, *, exit_code=0, booted=None):
        result = subprocess.CompletedProcess([], exit_code, json.dumps(report).encode(), b"")
        with mock.patch.object(base.os.path, "exists", return_value=True), \
             mock.patch.object(base.os.path, "realpath", return_value=booted or self.system), \
             mock.patch.object(base.subprocess, "run", return_value=result):
            return base.verify(self.system)

    def test_requires_expected_closure_and_all_required_checks(self):
        self.assertTrue(self.check(self.report))
        self.assertFalse(self.check(self.report, booted="/nix/store/other"))
        self.assertFalse(self.check(self.report, exit_code=1))
        self.assertFalse(self.check({**self.report, "checks": self.report["checks"][1:]}))
        self.assertFalse(self.check({**self.report, "checks": self.report["checks"] + [self.report["checks"][0]]}))
        self.assertFalse(self.check({**self.report, "checks": [
            {**item, "status": "warn"} if item["name"] == "system-paths" else item
            for item in self.report["checks"]]}))

    def test_base_digest_changes_with_checker_implementation(self):
        with mock.patch.object(base.first_boot_version, "code_digest", return_value=b"v1"):
            first = base.input_digest(self.system)
        with mock.patch.object(base.first_boot_version, "code_digest", return_value=b"v2"):
            self.assertNotEqual(first, base.input_digest(self.system))

    def test_other_booted_generation_requires_verified_transition(self):
        report = subprocess.CompletedProcess([], 0, json.dumps(self.report).encode(), b"")
        with mock.patch.object(base.os.path, "exists", return_value=True), \
             mock.patch.object(base.os.path, "realpath", return_value="/nix/store/other"), \
             mock.patch.object(base.subprocess, "run", return_value=report), \
             mock.patch.object(transition, "verify", return_value=True) as check:
            self.assertFalse(base.verify(self.system))
            self.assertTrue(base.verify(self.system, "/fixture/transition.json", "a" * 64))
            check.return_value = False
            self.assertFalse(base.verify(self.system, "/fixture/transition.json", "a" * 64))

    def test_pending_generation_is_not_a_verified_base(self):
        with mock.patch.object(base.os.path, "exists", return_value=True), \
             mock.patch.object(base.os.path, "realpath", side_effect=[self.system, "/nix/store/different"]), \
             mock.patch.object(base.subprocess, "run") as doctor:
            self.assertFalse(base.verify(self.system))
            doctor.assert_not_called()


if __name__ == "__main__":
    unittest.main()
