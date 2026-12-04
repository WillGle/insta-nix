#!/usr/bin/env python3
"""First-boot step fixtures use synthetic operations only."""

import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_state as state
import first_boot_step as step


class FirstBootStep(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-step-")
        os.chmod(self.temp.name, 0o700)

    def tearDown(self):
        self.temp.cleanup()

    def record(self):
        with state.locked_directory(self.temp.name) as fd:
            return state.read(fd)["tasks"]["base"]

    def test_success_requires_postcondition_and_repeat_is_noop(self):
        ready = [False]
        def apply():
            ready[0] = True
        operation = mock.Mock(side_effect=apply)
        self.assertEqual(step.run_step(self.temp.name, "base", "a" * 64,
                                      apply=operation, verify=lambda: ready[0]), "complete")
        self.assertEqual(step.run_step(self.temp.name, "base", "a" * 64,
                                      apply=operation, verify=lambda: ready[0]), "already-complete")
        operation.assert_called_once()
        self.assertEqual(self.record()["status"], "complete")

    def test_failed_or_unverified_step_never_marks_complete_and_can_retry(self):
        with self.assertRaises(state.StateError):
            step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None, verify=lambda: False)
        self.assertEqual(self.record()["status"], "failed")
        ready = [False]
        def apply():
            ready[0] = True
        self.assertEqual(step.run_step(self.temp.name, "base", "a" * 64,
                                      apply=apply, verify=lambda: ready[0]), "complete")

    def test_interruption_leaves_started_and_retries_after_fresh_check(self):
        with self.assertRaises(KeyboardInterrupt):
            step.run_step(self.temp.name, "base", "a" * 64,
                          apply=mock.Mock(side_effect=KeyboardInterrupt), verify=lambda: False)
        self.assertEqual(self.record()["status"], "started")
        ready = [False]
        def apply():
            ready[0] = True
        self.assertEqual(step.run_step(self.temp.name, "base", "a" * 64,
                                      apply=apply, verify=lambda: ready[0]), "complete")
        self.assertEqual(self.record()["status"], "complete")

    def test_lost_evidence_invalidates_previous_completion(self):
        step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None, verify=lambda: True)
        with self.assertRaises(OSError):
            step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None,
                          verify=mock.Mock(side_effect=OSError("unavailable")))
        self.assertEqual(self.record()["status"], "failed")

    def test_prerequisite_must_match_and_remain_verified(self):
        operation = mock.Mock()
        with self.assertRaises(state.StateError):
            step.run_step(self.temp.name, "secrets", "b" * 64, apply=operation, verify=lambda: True)
        step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None, verify=lambda: True)
        for expected, valid in (("b" * 64, True), ("a" * 64, False)):
            with self.assertRaises(state.StateError):
                step.run_step(self.temp.name, "secrets", "b" * 64, apply=operation, verify=lambda: True,
                              prerequisites={"base": (expected, lambda: valid)})
            step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None, verify=lambda: True)
        operation.assert_not_called()
        self.assertEqual(step.run_step(self.temp.name, "secrets", "b" * 64, apply=operation,
                                      verify=lambda: True, prerequisites={"base": ("a" * 64, lambda: True)}),
                         "complete")

    def test_changing_prerequisite_invalidates_dependent_records(self):
        step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None, verify=lambda: True)
        step.run_step(self.temp.name, "secrets", "b" * 64, apply=lambda: None, verify=lambda: True,
                      prerequisites={"base": ("a" * 64, lambda: True)})
        step.run_step(self.temp.name, "base", "c" * 64, apply=lambda: None, verify=lambda: True)
        with state.locked_directory(self.temp.name) as fd:
            self.assertNotIn("secrets", state.read(fd)["tasks"])

    def test_failed_prerequisite_invalidates_previous_completion(self):
        step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None, verify=lambda: True)
        step.run_step(self.temp.name, "secrets", "b" * 64, apply=lambda: None, verify=lambda: True,
                      prerequisites={"base": ("a" * 64, lambda: True)})
        with self.assertRaises(state.StateError):
            step.run_step(self.temp.name, "secrets", "b" * 64, apply=lambda: None, verify=lambda: True,
                          prerequisites={"base": ("a" * 64, lambda: False)})
        with state.locked_directory(self.temp.name) as fd:
            tasks = state.read(fd)["tasks"]
            self.assertEqual(tasks["base"]["status"], "failed")
            self.assertNotIn("secrets", tasks)

    def test_different_requested_digest_does_not_invalidate_verified_prerequisite(self):
        step.run_step(self.temp.name, "base", "a" * 64, apply=lambda: None, verify=lambda: True)
        step.run_step(self.temp.name, "secrets", "b" * 64, apply=lambda: None, verify=lambda: True,
                      prerequisites={"base": ("a" * 64, lambda: True)})
        check = mock.Mock(return_value=True)
        with self.assertRaises(state.StateError):
            step.run_step(self.temp.name, "secrets", "b" * 64, apply=lambda: None, verify=lambda: True,
                          prerequisites={"base": ("c" * 64, check)})
        check.assert_not_called()
        with state.locked_directory(self.temp.name) as fd:
            tasks = state.read(fd)["tasks"]
            self.assertEqual(tasks["base"]["status"], "complete")
            self.assertEqual(tasks["base"]["inputDigest"], "a" * 64)
            self.assertEqual(tasks["secrets"]["status"], "failed")


if __name__ == "__main__":
    unittest.main()
