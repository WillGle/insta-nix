#!/usr/bin/env python3
"""C01 verification uses synthetic metadata and a mocked checker."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_secrets as secrets


class SecretsVerification(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-secrets-")
        self.manifest = Path(self.temp.name) / "manifest.json"
        self.checker = "/nix/store/" + "a" * 32 + "-fixture/bin/secret-check"
        self.record = {"name": "fixture", "required": True, "path": "/run/secrets/fixture",
                       "purpose": "restic-password", "application": "restic"}
        self.manifest.write_text(json.dumps({"schema": 1, "backend": "sops-nix", "secrets": [self.record]}))
        self.content = self.manifest.read_bytes()

    def tearDown(self):
        self.temp.cleanup()

    def test_requires_explicit_nonempty_enrollment_and_successful_checker(self):
        success = subprocess.CompletedProcess([], 0, json.dumps({"schema": 1, "backend": "sops-nix", "result": "ok",
                                                                  "secrets": [{**self.record, "state": "ok"}]}).encode(), b"")
        with mock.patch.object(secrets.subprocess, "run", return_value=success):
            self.assertTrue(secrets.verify(self.checker, str(self.manifest), self.content))
        with mock.patch.object(secrets.subprocess, "run", return_value=subprocess.CompletedProcess([], 3, b"", b"")):
            self.assertFalse(secrets.verify(self.checker, str(self.manifest), self.content))
        self.manifest.write_text('{"schema":1,"backend":"sops-nix","secrets":[]}')
        with self.assertRaises(secrets.state.StateError):
            secrets.manifest_bytes(str(self.manifest))

    def test_missing_or_mismatched_checker_evidence_is_not_success(self):
        for records in ([], [{**self.record, "required": False, "state": "ok"}],
                        [{**self.record, "state": "missing"}], [{**self.record, "state": "ok"}] * 2,
                        [{**self.record, "path": "/run/secrets/other", "state": "ok"}],
                        [{**self.record, "application": "other", "state": "ok"}]):
            report = {"schema": 1, "backend": "sops-nix", "result": "ok", "secrets": records}
            result = subprocess.CompletedProcess([], 0, json.dumps(report).encode(), b"")
            with self.subTest(records=records), mock.patch.object(secrets.subprocess, "run", return_value=result):
                self.assertFalse(secrets.verify(self.checker, str(self.manifest), self.content))

    def test_changed_manifest_and_untrusted_checker_are_rejected(self):
        self.manifest.write_text(self.manifest.read_text() + " ")
        with mock.patch.object(secrets.subprocess, "run") as run:
            self.assertFalse(secrets.verify(self.checker, str(self.manifest), self.content))
            run.assert_not_called()
        with self.assertRaises(secrets.state.StateError):
            secrets.verify("/tmp/secret-check", str(self.manifest), self.content)

    def test_non_store_manifest_symlink_is_rejected(self):
        link = Path(self.temp.name) / "link.json"
        link.symlink_to(self.manifest)
        with self.assertRaises(secrets.state.StateError):
            secrets.manifest_bytes(str(link))


if __name__ == "__main__":
    unittest.main()
