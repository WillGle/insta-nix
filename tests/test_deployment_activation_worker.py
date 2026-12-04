#!/usr/bin/env python3
"""Worker fixture mocks every host-changing operation."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_activation_worker as worker
import deployment_contract as contract
import deployment_state as journal
from test_deployment_contract import DeploymentContract


class ActivationWorker(unittest.TestCase):
    def test_only_bound_healthy_candidate_is_committed(self):
        sample = DeploymentContract()
        sample.setUp()
        value = sample.value
        identity = {"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}
        host = json.dumps(identity).encode()
        inventory = json.dumps({"identity": identity}).encode()
        value["hostIdentitySha256"] = hashlib.sha256(host).hexdigest()
        value["inventorySha256"] = hashlib.sha256(inventory).hexdigest()
        with tempfile.TemporaryDirectory(prefix="e02-worker-") as directory:
            os.chmod(directory, 0o700)
            for name, content in (("contract.json", json.dumps(value).encode()),
                                  ("inventory.json", inventory), ("host-identity.json", host)):
                path = Path(directory) / name
                path.write_bytes(content)
                path.chmod(0o600)
            now = int(time.time())
            for phase in ("prepared", "armed"):
                journal.advance(directory, "a" * 32, contract.digest(value), phase, now + 300)
            realpath = os.path.realpath
            def resolve(path, *args, **kwargs):
                if str(path) == "/run/current-system":
                    return value["knownGood"]
                if str(path) == worker.rollback.PROFILE:
                    return value["system"]
                return realpath(path, *args, **kwargs)
            with mock.patch.object(worker.os.path, "realpath", side_effect=resolve), \
                 mock.patch.object(worker.vault, "verify", return_value=True), \
                 mock.patch.object(worker.rollback.checks, "gc_root_protects", return_value=True), \
                 mock.patch.object(worker.rollback.checks, "boot_entry_present", return_value=True), \
                 mock.patch.object(worker.rollback, "closure_valid", return_value=True), \
                 mock.patch.object(worker, "watchdog_ready", return_value=True), \
                 mock.patch.object(worker.health, "assess", return_value={"result": "PASS"}), \
                 mock.patch.object(worker.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as command:
                self.assertEqual(worker.run(directory, clock=lambda: now), "health-check")
                self.assertEqual(command.call_count, 2)
                self.assertEqual(journal.status(directory)["state"]["phase"], "health-check")
