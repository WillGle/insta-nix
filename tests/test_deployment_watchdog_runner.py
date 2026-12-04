#!/usr/bin/env python3
"""Runner fixture uses temporary files and mocked disk/switch callbacks."""
import hashlib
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
import deployment_state as journal
import deployment_watchdog_runner as runner
import first_boot_state as state
from test_deployment_contract import DeploymentContract


class WatchdogRunner(unittest.TestCase):
    def test_expired_bound_operation_checks_identity_before_rollback(self):
        case = DeploymentContract()
        case.setUp()
        value = case.value
        identity = {"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}
        raw_identity = json.dumps(identity).encode()
        raw_inventory = json.dumps({"identity": identity}).encode()
        value["hostIdentitySha256"] = hashlib.sha256(raw_identity).hexdigest()
        value["inventorySha256"] = hashlib.sha256(raw_inventory).hexdigest()
        with tempfile.TemporaryDirectory(prefix="watchdog-runner-") as directory:
            os.chmod(directory, 0o700)
            for name, raw in (("contract.json", json.dumps(value).encode()), ("inventory.json", raw_inventory),
                              ("host-identity.json", raw_identity)):
                path = Path(directory) / name
                path.write_bytes(raw)
                path.chmod(0o600)
            now = int(time.time())
            digest = contract.digest(value)
            journal.advance(directory, "a" * 32, digest, "prepared", now + 30)
            journal.advance(directory, "a" * 32, digest, "armed", now + 30)
            with mock.patch.object(runner.vault, "verify", return_value=True), \
                 mock.patch.object(runner.quiesce, "quiesce", return_value=True), \
                 mock.patch.object(runner.rollback, "rollback", return_value=True) as switch, \
                 mock.patch.object(runner.rollback, "verify", return_value=True):
                self.assertEqual(runner.run(directory, now), "wait")
                self.assertEqual(runner.run(directory, now + 30), "rolled-back")
                switch.assert_called_once_with(value["knownGood"], runner.GC_ROOT)
            Path(directory, "host-identity.json").write_text("{}")
            with self.assertRaises(state.StateError):
                runner.run(directory, now + 30)
