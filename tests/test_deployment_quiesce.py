#!/usr/bin/env python3
"""No real systemd operation is invoked."""
from pathlib import Path
import subprocess
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_quiesce as quiesce


class Quiesce(unittest.TestCase):
    def test_stop_requires_managed_unit_and_inactive_state(self):
        values = {"LoadState": "loaded", "KillMode": "control-group", "ActiveState": "inactive", "ControlGroup": ""}
        def run(argv, **_):
            if "stop" in argv:
                return subprocess.CompletedProcess(argv, 0, b"")
            name = next(x.split("=", 1)[1] for x in argv if x.startswith("--property="))
            return subprocess.CompletedProcess(argv, 0, values[name].encode())
        with mock.patch.object(quiesce.subprocess, "run", side_effect=run) as command:
            self.assertTrue(quiesce.quiesce())
            self.assertTrue(any("stop" in call.args[0] for call in command.call_args_list))
            values["ActiveState"] = "deactivating"
            self.assertFalse(quiesce.quiesce())
            values["LoadState"] = "not-found"
            command.reset_mock()
            self.assertFalse(quiesce.quiesce())
            self.assertFalse(any("stop" in call.args[0] for call in command.call_args_list))
            values["LoadState"] = "loaded"
            values["KillMode"] = "process"
            self.assertFalse(quiesce.quiesce())
