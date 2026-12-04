#!/usr/bin/env python3
"""Health fixtures execute no host commands."""
from pathlib import Path
import subprocess
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_health as health


class DeploymentHealth(unittest.TestCase):
    def test_critical_failures_and_optional_unknown(self):
        policy = {"criticalUnits": ["sshd.service", "network-online.target"], "requireDefaultRoute": True}
        target = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        def runner(argv, **kwargs):
            if argv[0] == "ip":
                return subprocess.CompletedProcess(argv, 0, b'[{"dev":"eth0","gateway":"192.0.2.1"}]')
            return subprocess.CompletedProcess(argv, 0, b"")
        with mock.patch.object(health.os.path, "realpath", return_value=target), \
             mock.patch.object(health.subprocess, "run", side_effect=runner) as run:
            result = health.assess(policy, target)
            self.assertEqual(result["result"], "PASS")
            self.assertEqual(result["optional"], "UNKNOWN")
            def failed(argv, **kwargs):
                if "sshd.service" in argv:
                    return subprocess.CompletedProcess(argv, 3, b"")
                return runner(argv, **kwargs)
            run.side_effect = failed
            self.assertEqual(health.assess(policy, target)["result"], "FAIL")
            run.side_effect = lambda argv, **kwargs: subprocess.CompletedProcess(argv, 0, b"[]" if argv[0] == "ip" else b"")
            self.assertEqual(health.assess(policy, target)["result"], "FAIL")
        with mock.patch.object(health.os.path, "realpath", return_value="/wrong"), \
             mock.patch.object(health.subprocess, "run", side_effect=runner):
            self.assertEqual(health.assess(policy, target)["result"], "FAIL")
        for invalid in ({"criticalUnits": [], "requireDefaultRoute": True},
                        {"criticalUnits": ["--bad.service"], "requireDefaultRoute": True},
                        {"criticalUnits": ["ok.service", "ok.service"], "requireDefaultRoute": True},
                        {"criticalUnits": ["ok.service"], "requireDefaultRoute": 1}):
            with self.assertRaises(ValueError):
                health.validate_policy(invalid)
