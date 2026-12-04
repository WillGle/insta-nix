#!/usr/bin/env python3
"""Staging fixtures use mocked C04 calls and synthetic directories."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_restore_stage as staging


class RestoreStaging(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-stage-")
        self.parent = Path(self.temp.name)
        os.chmod(self.parent, 0o700)
        self.target = str(self.parent / "snapshot")
        self.args = {"data_tool": "/nix/store/" + "a" * 32 + "-fixture/bin/insta-nix-data",
                     "snapshot": "b" * 64, "destination": self.target,
                     "environment": {"RESTIC_REPOSITORY": "synthetic", "RESTIC_PASSWORD_FILE": "/fixture/password"}}

    def tearDown(self):
        self.temp.cleanup()

    def test_verified_restore_targets_only_new_private_staging(self):
        def run(argv, **kwargs):
            self.assertEqual(argv[1:], ["restore", "b" * 64, self.target])
            Path(self.target).mkdir(mode=0o700)
            return subprocess.CompletedProcess(argv, 0)
        with mock.patch.object(staging.subprocess, "run", side_effect=run) as called:
            result = staging.stage(**{**self.args, "environment": {**self.args["environment"],
                                                                    "INSTA_NIX_BACKUP_TEST_FIXTURE": "0"}})
        self.assertEqual(result["verification"], "restic-restore-verify")
        self.assertFalse(result["approved"])
        self.assertTrue(staging.contents_match(result))
        (Path(self.target) / "changed").write_text("fixture")
        self.assertFalse(staging.contents_match(result))
        called.assert_called_once()
        with self.assertRaises(staging.RestorePlanError):
            staging.stage(**self.args)

    def test_failed_restore_preserves_partial_data(self):
        def fail(argv, **kwargs):
            Path(self.target).mkdir()
            (Path(self.target) / "partial").write_text("fixture")
            raise subprocess.CalledProcessError(1, argv)
        with mock.patch.object(staging.subprocess, "run", side_effect=fail):
            with self.assertRaises(staging.RestorePlanError):
                staging.stage(**self.args)
        self.assertEqual((Path(self.target) / "partial").read_text(), "fixture")

    def test_invalid_snapshot_or_credentials_never_start_restore(self):
        with mock.patch.object(staging.subprocess, "run") as run:
            for changed in ({"snapshot": "latest"}, {"data_tool": "/tmp/tool"},
                            {"environment": {"RESTIC_PASSWORD": "invalid"}},
                            {"environment": {"RESTIC_REPOSITORY": "synthetic"}},
                            {"environment": {**self.args["environment"], "INSTA_NIX_BACKUP_TEST_FIXTURE": "1"}}):
                with self.assertRaises(staging.RestorePlanError):
                    staging.stage(**{**self.args, **changed})
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
