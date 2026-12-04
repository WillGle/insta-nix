#!/usr/bin/env python3
"""Controller fixtures never invoke real activation, disks, or systemd."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_contract as contract
import deployment_controller as controller
import deployment_state as journal
import first_boot_state as state
from test_deployment_contract import DeploymentContract


class DeploymentController(unittest.TestCase):
    def test_approval_and_all_checks_required_before_start(self):
        sample = DeploymentContract()
        sample.setUp()
        value = sample.value
        host = json.dumps({"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}).encode()
        inventory = json.dumps({"identity": json.loads(host)}).encode()
        value["hostIdentitySha256"] = hashlib.sha256(host).hexdigest()
        value["inventorySha256"] = hashlib.sha256(inventory).hexdigest()
        digest = contract.digest(value)
        evidence = {"gc_root": controller.runner.GC_ROOT}
        with tempfile.TemporaryDirectory(prefix="e02-controller-") as directory:
            os.chmod(directory, 0o700)
            now = int(time.time())
            with mock.patch.object(controller.plan, "inspect", return_value={"contractSha256": digest, "checks": {"release": "FAIL"}}) as inspect, \
                 mock.patch.object(controller.worker, "watchdog_ready", return_value=True):
                start = mock.Mock(return_value=True)
                with self.assertRaises(state.StateError):
                    controller.apply(value, evidence, inventory, host, digest, directory=directory, now=now, start=start)
                self.assertEqual(journal.status(directory)["state"], "not-initialized")
                start.assert_not_called()
                inspect.return_value = {"contractSha256": digest, "checks": {"release": "PASS"}}
                with self.assertRaises(state.StateError):
                    controller.apply(value, evidence, inventory, host, "0" * 64, directory=directory, now=now, start=start)
                inspect.return_value["closureDiff"] = "fixture closure changes"
                displayed = io.StringIO()
                def start_after_report():
                    self.assertIn("fixture closure changes", displayed.getvalue())
                    return True
                start.side_effect = start_after_report
                with contextlib.redirect_stdout(displayed):
                    result = controller.apply(value, evidence, inventory, host, digest, directory=directory, now=now, start=start)
                self.assertIn('"release": "PASS"', displayed.getvalue())
                self.assertEqual(result["activation"], "started-asynchronously")
                self.assertEqual(journal.status(directory)["state"]["phase"], "armed")
                start.assert_called_once_with()

    def test_manual_rollback_requires_matching_approval_and_is_durable(self):
        sample = DeploymentContract()
        sample.setUp()
        value = sample.value
        digest = contract.digest(value)
        with tempfile.TemporaryDirectory(prefix="e02-manual-") as directory:
            os.chmod(directory, 0o700)
            for phase in ("prepared", "armed", "activating", "health-check", "committed"):
                journal.advance(directory, "a" * 32, digest, phase, 100)
            start = mock.Mock(return_value=False)
            with self.assertRaises(state.StateError):
                controller.request_rollback(directory, value, "0" * 64, start=start)
            start.assert_not_called()
            altered = {**value, "knownGood": "/nix/store/" + "7" * 32 + "-nixos-system-other"}
            with self.assertRaises(state.StateError):
                controller.request_rollback(directory, altered, contract.digest(altered), start=start)
            start.assert_not_called()
            self.assertEqual(journal.status(directory)["state"]["phase"], "committed")
            with self.assertRaises(state.StateError):
                controller.request_rollback(directory, value, digest, start=start)
            self.assertEqual(journal.status(directory)["state"]["phase"], "rolling-back")
            start.return_value = True
            self.assertEqual(controller.request_rollback(directory, value, digest, start=start)["phase"], "rolling-back")
