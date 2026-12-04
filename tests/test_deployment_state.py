#!/usr/bin/env python3
"""Deployment journal fixtures use private temporary directories."""
import os
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_contract as contract
import deployment_state as journal
import deployment_watchdog as watchdog
import first_boot_state as storage


class DeploymentState(unittest.TestCase):
    def test_watchdog_decides_from_durable_phase_and_deadline(self):
        for phase in ("armed", "activating", "health-check"):
            with self.subTest(phase=phase):
                self.assertEqual(watchdog.decision({"phase": phase, "deadline": 100}, 99), "wait")
                self.assertEqual(watchdog.decision({"phase": phase, "deadline": 100}, 100), "rollback")
        self.assertEqual(watchdog.decision({"phase": "rolling-back", "deadline": 100}, 1), "resume-rollback")
        self.assertEqual(watchdog.decision({"phase": "committed", "deadline": 100}, 101), "complete")
        with self.assertRaises(storage.StateError):
            watchdog.decision({"phase": "unknown", "deadline": 100}, 1)

    def test_expiry_rolls_back_only_bound_target_and_records_verification(self):
        value = {"schema": 1, "revision": "a" * 40, "tag": "release-stable-test",
                 "manifestSha256": "b" * 64, "inventorySha256": "c" * 64,
                 "trustAnchorSha256": "d" * 64, "system": "/nix/store/" + "e" * 32 + "-nixos-system-new",
                 "knownGood": "/nix/store/" + "f" * 32 + "-nixos-system-old",
                 "hostIdentitySha256": "1" * 64, "backupRepositoryId": "2" * 64,
                 "backupMaxAgeSeconds": 3600, "minimumFreeBytes": 1, "recoveryPlanSha256": "3" * 64,
                 "watchdogSeconds": 60, "healthPolicy": {"criticalUnits": ["sshd.service"], "requireDefaultRoute": True}}
        with tempfile.TemporaryDirectory(prefix="e02-watchdog-") as directory:
            os.chmod(directory, 0o700)
            digest = contract.digest(value)
            journal.advance(directory, "a" * 32, digest, "prepared", 100)
            journal.advance(directory, "a" * 32, digest, "armed", 100)
            calls, alerts = [], []
            def rollback(target):
                calls.append(target)
                return True
            def verify(target, policy):
                return target == value["knownGood"] and policy == value["healthPolicy"]
            def alert(phase, operation):
                alerts.append((phase, operation))
            self.assertEqual(watchdog.enforce(directory, value, 99, rollback=rollback, verify=verify, alert=alert), "wait")
            self.assertEqual(calls, [])
            with self.assertRaises(storage.StateError):
                watchdog.enforce(directory, {**value, "knownGood": "/nix/store/" + "4" * 32 + "-nixos-system-other"}, 100,
                                 rollback=rollback, verify=verify, alert=alert)
            self.assertEqual(watchdog.enforce(directory, value, 100, rollback=rollback, verify=verify, alert=alert), "rolled-back")
            self.assertEqual(calls, [value["knownGood"]])
            self.assertEqual(alerts, [("rolled-back", "a" * 32)])
            self.assertEqual(journal.status(directory)["state"]["phase"], "rolled-back")
            self.assertEqual(watchdog.enforce(directory, value, 101, rollback=rollback, verify=verify, alert=alert), "complete")

    def test_watchdog_failure_is_durable_and_retryable(self):
        from test_deployment_contract import DeploymentContract
        case = DeploymentContract()
        case.setUp()
        value = case.value
        with tempfile.TemporaryDirectory(prefix="e02-watchdog-failure-") as directory:
            os.chmod(directory, 0o700)
            digest = contract.digest(value)
            for phase in ("prepared", "armed", "activating"):
                journal.advance(directory, "b" * 32, digest, phase, 100)
            alerts = []
            def rollback(target):
                with self.assertRaises(storage.StateError):
                    journal.advance(directory, "b" * 32, digest, "health-check", 100)
                return True
            result = watchdog.enforce(directory, value, 100, rollback=rollback,
                                      verify=lambda *_: False, alert=lambda phase, _: alerts.append(phase))
            self.assertEqual(result, "rollback-failed")
            self.assertEqual(journal.status(directory)["state"]["phase"], "rollback-failed")
            result = watchdog.enforce(directory, value, 101, rollback=rollback,
                                      verify=lambda *_: True, alert=lambda phase, _: alerts.append(phase))
            self.assertEqual(result, "rolled-back")
            self.assertEqual(alerts, ["rollback-failed", "rolled-back"])

    def test_status_does_not_initialize_state(self):
        with tempfile.TemporaryDirectory(prefix="e02-status-") as parent:
            missing = Path(parent) / "missing"
            self.assertEqual(journal.status(str(missing))["state"], "not-initialized")
            self.assertFalse(missing.exists())
            os.chmod(parent, 0o700)
            self.assertEqual(journal.status(parent)["liveVerification"], "not-run")
            self.assertEqual(list(Path(parent).iterdir()), [])

    def test_atomic_transitions_resume_and_exclusive_lock(self):
        with tempfile.TemporaryDirectory(prefix="e02-state-") as directory:
            os.chmod(directory, 0o700)
            args = (directory, "a" * 32, "b" * 64)
            self.assertEqual(journal.advance(*args, "prepared", 12345)["phase"], "prepared")
            with storage.locked_directory(directory) as fd:
                self.assertEqual(journal.read(fd)["phase"], "prepared")
                with self.assertRaises(storage.StateError):
                    journal.advance(*args, "armed", 12345)
            with self.assertRaises(storage.StateError):
                journal.advance(*args, "committed", 12345)
            self.assertEqual(journal.advance(*args, "armed", 12345)["phase"], "armed")
            with self.assertRaises(storage.StateError):
                journal.advance(directory, "c" * 32, "b" * 64, "activating", 12345)
            self.assertEqual(journal.advance(*args, "rolling-back", 12345)["phase"], "rolling-back")
            self.assertEqual(journal.advance(*args, "rolled-back", 12345)["phase"], "rolled-back")
            self.assertEqual(Path(directory, "deployment.json").stat().st_mode & 0o777, 0o600)
            with self.assertRaises(storage.StateError):
                journal.advance(*args, "armed", 12345)


if __name__ == "__main__":
    unittest.main()
