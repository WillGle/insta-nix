#!/usr/bin/env python3
"""Stage CLI defaults to a read-only plan without touching fixtures."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class StageCli(unittest.TestCase):
    def test_plan_and_missing_confirmation_never_create_state(self):
        with tempfile.TemporaryDirectory(prefix="d05-stage-cli-") as directory:
            base = Path(directory)
            state = base / "absent-state"
            destination = base / "absent-target"
            script = Path(__file__).resolve().parents[1] / "install/first_boot_stage.py"
            args = [sys.executable, str(script), "--state-dir", str(state), "--expected-system", "/not-inspected",
                    "--secret-manifest", "/not-inspected", "--secret-checker", "/not-inspected",
                    "--inventory", "/not-inspected", "--inventory-sha256", "a" * 64,
                    "--disk-by-id", "/not-inspected", "--disk-serial", "fixture",
                    "--data-tool", "/not-inspected", "--snapshot", "b" * 64,
                    "--destination", str(destination)]
            result = subprocess.run(args, capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)["approval"], "not-granted")
            result = subprocess.run(args + ["--apply"], capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 2)
            self.assertFalse(state.exists())
            self.assertFalse(destination.exists())


if __name__ == "__main__":
    unittest.main()
