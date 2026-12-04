#!/usr/bin/env python3
"""Activation transition fixtures do not switch a system."""
import os
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_activation as activation
import deployment_contract as contract
import deployment_state as journal
import first_boot_state as state
from test_deployment_contract import DeploymentContract


class Activation(unittest.TestCase):
    def test_remote_confirmation_is_required_to_commit(self):
        sample = DeploymentContract()
        sample.setUp()
        value = sample.value
        with tempfile.TemporaryDirectory(prefix="e02-remote-") as directory:
            os.chmod(directory, 0o700)
            for phase in ("prepared", "armed", "activating"):
                journal.advance(directory, "b" * 32, contract.digest(value), phase, 100)
            result = activation.complete(directory, value, clock=lambda: 50,
                                         verify=lambda *_: True, remote_confirmed=lambda: False)
            self.assertEqual(result["phase"], "health-check")
            self.assertEqual(journal.status(directory)["state"]["phase"], "health-check")

    def test_commit_requires_bound_health_before_deadline(self):
        sample = DeploymentContract()
        sample.setUp()
        value = sample.value
        for outcome in ("success", "expired", "unhealthy", "watchdog"):
            with self.subTest(outcome=outcome), tempfile.TemporaryDirectory(prefix="e02-activation-") as directory:
                os.chmod(directory, 0o700)
                digest = contract.digest(value)
                for phase in ("prepared", "armed"):
                    journal.advance(directory, "a" * 32, digest, phase, 100)
                with self.assertRaises(state.StateError):
                    activation.begin(directory, value, clock=lambda: 100, revalidate=lambda: True)
                activation.begin(directory, value, clock=lambda: 50, revalidate=lambda: True)
                def verify(system, policy):
                    self.assertEqual((system, policy), (value["system"], value["healthPolicy"]))
                    if outcome == "watchdog":
                        journal.advance(directory, "a" * 32, digest, "rolling-back", 100)
                    return outcome != "unhealthy"
                clock = lambda: 100 if outcome == "expired" and journal.status(directory)["state"]["phase"] == "health-check" else 50
                if outcome == "success":
                    self.assertEqual(activation.complete(directory, value, clock=clock, verify=verify, remote_confirmed=lambda: True)["phase"], "committed")
                else:
                    with self.assertRaises(state.StateError):
                        activation.complete(directory, value, clock=clock, verify=verify, remote_confirmed=lambda: True)
                    self.assertNotEqual(journal.status(directory)["state"]["phase"], "committed")
                    if outcome != "watchdog":
                        self.assertTrue(activation.request_rollback(directory, value))
                        self.assertEqual(journal.status(directory)["state"]["phase"], "rolling-back")

    def test_reconnect_confirms_exact_operation_before_deadline(self):
        sample = DeploymentContract()
        sample.setUp()
        value = sample.value
        digest = contract.digest(value)
        with tempfile.TemporaryDirectory(prefix="e02-confirm-") as directory:
            os.chmod(directory, 0o700)
            for phase in ("prepared", "armed", "activating", "health-check"):
                journal.advance(directory, "a" * 32, digest, phase, 100)
            for operation, now, healthy in (("b" * 32, 50, True), ("a" * 32, 100, True), ("a" * 32, 50, False)):
                with self.assertRaises(state.StateError):
                    activation.confirm(directory, value, operation, clock=lambda: now, verify=lambda *_: healthy)
            def competing(*_):
                journal.advance(directory, "a" * 32, digest, "rolling-back", 100)
                return True
            with self.assertRaises(state.StateError):
                activation.confirm(directory, value, "a" * 32, clock=lambda: 50, verify=competing)
            self.assertEqual(journal.status(directory)["state"]["phase"], "rolling-back")
        with tempfile.TemporaryDirectory(prefix="e02-confirm-ok-") as directory:
            os.chmod(directory, 0o700)
            for phase in ("prepared", "armed", "activating", "health-check"):
                journal.advance(directory, "a" * 32, digest, phase, 100)
            self.assertEqual(activation.confirm(directory, value, "a" * 32, clock=lambda: 50,
                                                verify=lambda *_: True)["phase"], "committed")
