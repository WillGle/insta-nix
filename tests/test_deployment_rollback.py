#!/usr/bin/env python3
"""No real Nix profile, generation, or systemd state is changed."""
from pathlib import Path
import subprocess
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_rollback as rollback


class DeploymentRollback(unittest.TestCase):
    def test_only_intact_protected_generation_can_be_switched_and_verified(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        root = "/nix/var/nix/gcroots/insta-nix/known-good"
        def run(argv, **_):
            if "--requisites" in argv:
                return subprocess.CompletedProcess(argv, 0, (system + "\n").encode())
            return subprocess.CompletedProcess(argv, 0, b"")
        with mock.patch.object(rollback.os, "geteuid", return_value=0), \
             mock.patch.object(rollback.checks, "gc_root_protects", return_value=True) as gc, \
             mock.patch.object(rollback.checks, "boot_entry_present", return_value=True), \
             mock.patch.object(rollback.subprocess, "run", side_effect=run) as command:
            self.assertTrue(rollback.rollback(system, root))
            self.assertIn(mock.call(["nix-env", "--profile", rollback.PROFILE, "--set", system],
                                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL, timeout=300, check=False, env=rollback.ENV), command.call_args_list)
            command.reset_mock()
            gc.return_value = False
            self.assertFalse(rollback.rollback(system, root))
            command.assert_not_called()
        with mock.patch.object(rollback.os.path, "realpath", return_value=system), \
             mock.patch.object(rollback.health, "assess", return_value={"result": "FAIL"}):
            self.assertFalse(rollback.verify(system, {"criticalUnits": ["sshd.service"], "requireDefaultRoute": True}))
