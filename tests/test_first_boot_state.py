#!/usr/bin/env python3
"""First-boot state fixtures use temporary directories and no real services."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_state as state


class FirstBootState(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-state-")
        self.directory = Path(self.temp.name)
        os.chmod(self.directory, 0o700)

    def tearDown(self):
        self.temp.cleanup()

    def test_retries_and_input_change_do_not_reuse_completion(self):
        with state.locked_directory(self.directory) as fd:
            current = state.read(fd)
            with self.assertRaises(state.StateError):
                state.update(fd, current, "base", "a" * 64, "complete")
            started = state.update(fd, current, "base", "a" * 64, "started")
            failed = state.update(fd, started, "base", "a" * 64, "failed")
            retried = state.update(fd, failed, "base", "a" * 64, "started")
            complete = state.update(fd, retried, "base", "a" * 64, "complete")
            with self.assertRaises(state.StateError):
                state.update(fd, complete, "base", "a" * 64, "started")
            with self.assertRaises(state.StateError):
                state.update(fd, failed, "base", "a" * 64, "started")
            changed = state.update(fd, complete, "base", "b" * 64, "started")
            self.assertEqual(changed["tasks"]["base"]["status"], "started")
            self.assertEqual(state.read(fd), changed)
            self.assertEqual((self.directory / "first-boot.json").stat().st_mode & 0o777, 0o600)

    def test_corrupt_fifo_and_unsafe_state_are_rejected(self):
        path = self.directory / "first-boot.json"
        with state.locked_directory(self.directory) as fd:
            path.write_text('{"schema":1,"schema":1,"tasks":{}}')
            os.chmod(path, 0o600)
            with self.assertRaises(state.StateError):
                state.read(fd)
            path.unlink()
            os.mkfifo(path, 0o600)
            with self.assertRaises(state.StateError):
                state.read(fd)

    def test_concurrent_lock_is_rejected(self):
        with state.locked_directory(self.directory):
            with self.assertRaises(state.StateError), state.locked_directory(self.directory):
                pass

    def test_status_is_read_only_and_does_not_claim_live_verification(self):
        report = state.status(self.directory)
        self.assertEqual(report["liveVerification"], "not-run")
        self.assertEqual(report["tasks"]["base"]["status"], "pending")
        self.assertEqual(list(self.directory.iterdir()), [])
        with state.locked_directory(self.directory) as fd:
            current = state.update(fd, state.read(fd), "base", "a" * 64, "started")
            state.update(fd, current, "base", "a" * 64, "complete")
        report = state.status(self.directory)
        self.assertEqual(report["tasks"]["base"]["status"], "complete")
        self.assertEqual(report["liveVerification"], "not-run")

    def test_status_cli_does_not_create_missing_state(self):
        missing = self.directory / "absent"
        command = [sys.executable, str(Path(__file__).resolve().parents[1] / "install/first_boot_status.py"),
                   "--state-dir", str(missing)]
        result = subprocess.run(command, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual(report["state"], "not-initialized")
        self.assertEqual(report["ownerActions"]["status"], "review-required")
        self.assertEqual({item["action"] for item in report["ownerActions"]["items"]},
                         {"application-login", "oauth-authorization", "multi-factor-authentication",
                          "application-restore-verification"})
        self.assertTrue(all(item["status"] == "unknown-if-required"
                            for item in report["ownerActions"]["items"]))
        self.assertFalse(missing.exists())


if __name__ == "__main__":
    unittest.main()
