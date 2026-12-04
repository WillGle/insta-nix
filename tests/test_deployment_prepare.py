#!/usr/bin/env python3
"""Journal preparation fixtures perform no activation or real host checks."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_contract as contract
import deployment_prepare as prepare
import deployment_state as journal
import first_boot_state as state
from test_deployment_contract import DeploymentContract


class DeploymentPrepare(unittest.TestCase):
    def test_exact_approval_and_watchdog_before_arming(self):
        base = DeploymentContract()
        base.setUp()
        value = base.value
        host = json.dumps({"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}).encode()
        inventory = json.dumps({"identity": json.loads(host)}).encode()
        value["hostIdentitySha256"] = hashlib.sha256(host).hexdigest()
        value["inventorySha256"] = hashlib.sha256(inventory).hexdigest()
        digest = contract.digest(value)
        with tempfile.TemporaryDirectory(prefix="deployment-prepare-") as directory:
            os.chmod(directory, 0o700)
            def fail(*, approval=digest, preflight=lambda: True, watchdog_ready=lambda: True, clock=lambda: 1000):
                with self.assertRaises(state.StateError):
                    prepare.prepare(directory, value, inventory, host, approval, 1000,
                                    preflight=preflight, watchdog_ready=watchdog_ready, clock=lambda: 1000)
            fail(approval="0" * 64)
            fail(preflight=lambda: False)
            fail(watchdog_ready=lambda: False)
            self.assertFalse(Path(directory, "deployment.json").exists())
            result = prepare.prepare(directory, value, inventory, host, digest, 1000,
                                     preflight=lambda: True, watchdog_ready=lambda: True, clock=lambda: 1000)
            self.assertEqual(result["phase"], "armed")
            self.assertEqual(result["deadline"], 1000 + value["watchdogSeconds"])
            self.assertEqual(journal.status(directory)["state"]["contractSha256"], digest)
            for name in ("contract.json", "host-identity.json", "inventory.json"):
                self.assertEqual(Path(directory, name).stat().st_mode & 0o777, 0o600)
            fail()

    def test_resume_prepared_and_existing_matching_evidence_without_resetting_deadline(self):
        base = DeploymentContract()
        base.setUp()
        value = base.value
        host = json.dumps({"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}).encode()
        inventory = json.dumps({"identity": json.loads(host)}).encode()
        value["hostIdentitySha256"] = hashlib.sha256(host).hexdigest()
        value["inventorySha256"] = hashlib.sha256(inventory).hexdigest()
        digest = contract.digest(value)
        with tempfile.TemporaryDirectory(prefix="deployment-resume-") as directory:
            os.chmod(directory, 0o700)
            path = Path(directory, "inventory.json")
            path.write_bytes(b"incorrect")
            path.chmod(0o600)
            with self.assertRaises(state.StateError):
                prepare.prepare(directory, value, inventory, host, digest, 1000,
                                preflight=lambda: True, watchdog_ready=lambda: True, clock=lambda: 1000)
            self.assertEqual(path.read_bytes(), b"incorrect")
            path.write_bytes(inventory)
            journal.advance(directory, "a" * 32, digest, "prepared", 1050)
            result = prepare.prepare(directory, value, inventory, host, digest, 1000,
                                     preflight=lambda: True, watchdog_ready=lambda: True, clock=lambda: 1001)
            self.assertEqual((result["phase"], result["operation"], result["deadline"]),
                             ("armed", "a" * 32, 1050))

    def test_interrupted_evidence_write_does_not_publish_partial_file(self):
        with tempfile.TemporaryDirectory(prefix="deployment-evidence-") as directory:
            fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
            try:
                with mock.patch.object(prepare.os, "fsync", side_effect=OSError("simulated interruption")):
                    with self.assertRaises(OSError):
                        prepare._ensure_evidence(fd, "inventory.json", b"fixture")
                self.assertEqual(list(Path(directory).iterdir()), [])
                prepare._ensure_evidence(fd, "inventory.json", b"fixture")
                self.assertEqual(Path(directory, "inventory.json").read_bytes(), b"fixture")
                self.assertEqual(Path(directory, "inventory.json").stat().st_nlink, 1)
            finally:
                os.close(fd)

    def test_deadline_passing_during_evidence_write_does_not_arm(self):
        base = DeploymentContract()
        base.setUp()
        value = base.value
        host = json.dumps({"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}).encode()
        inventory = json.dumps({"identity": json.loads(host)}).encode()
        value["hostIdentitySha256"] = hashlib.sha256(host).hexdigest()
        value["inventorySha256"] = hashlib.sha256(inventory).hexdigest()
        with tempfile.TemporaryDirectory(prefix="deployment-deadline-") as directory:
            os.chmod(directory, 0o700)
            times = iter((1001, 1000 + value["watchdogSeconds"]))
            with self.assertRaises(state.StateError):
                prepare.prepare(directory, value, inventory, host, contract.digest(value), 1000,
                                preflight=lambda: True, watchdog_ready=lambda: True, clock=lambda: next(times))
            self.assertEqual(journal.status(directory)["state"]["phase"], "prepared")
