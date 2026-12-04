#!/usr/bin/env python3
"""Read-only deployment plan integration uses synthetic evidence and mocks."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import deployment_plan as plan


class DeploymentPlan(unittest.TestCase):
    def test_host_release_backup_and_closure_diff_are_required(self):
        with tempfile.TemporaryDirectory(prefix="e02-plan-") as directory:
            root = Path(directory)
            host = {"osWholeDiskById": "/dev/disk/by-id/fixture", "osSerial": "fixture"}
            paths = {}
            for name, data in {"host": host, "inventory": {"identity": host}, "backup": {}, "recovery": {}}.items():
                path = root / name
                path.write_text(json.dumps(data))
                paths[name] = path
            system = "/nix/store/" + "a" * 32 + "-nixos-system-new"
            known = "/nix/store/" + "b" * 32 + "-nixos-system-old"
            value = {"schema": 1, "revision": "c" * 40, "tag": "release-stable-fixture",
                     "manifestSha256": "d" * 64,
                     "inventorySha256": hashlib.sha256(paths["inventory"].read_bytes()).hexdigest(),
                     "trustAnchorSha256": "e" * 64, "system": system,
                     "knownGood": known, "hostIdentitySha256": hashlib.sha256(paths["host"].read_bytes()).hexdigest(),
                     "backupRepositoryId": "f" * 64, "backupMaxAgeSeconds": 3600, "minimumFreeBytes": 1,
                     "recoveryPlanSha256": hashlib.sha256(paths["recovery"].read_bytes()).hexdigest(), "watchdogSeconds": 300, "healthPolicy": {"criticalUnits": ["sshd.service"], "requireDefaultRoute": True}}
            args = dict(bundle="/fixture/bundle", trust_anchor="/fixture/key", identity="fixture", profile="laptop",
                        inventory=str(paths["inventory"]), backup_status=str(paths["backup"]),
                        recovery_plan=str(paths["recovery"]), host_identity=str(paths["host"]),
                        gc_root="/nix/var/nix/gcroots/insta-nix/known-good")
            disk = mock.Mock(f_bavail=1000, f_frsize=4096)
            realpath = plan.os.path.realpath
            def resolve(path, *args, **kwargs):
                if str(path) in ("/run/current-system", "/run/booted-system"):
                    return known
                return realpath(path, *args, **kwargs)
            def command(argv, **kwargs):
                if argv[0] == "nix-store" and "--requisites" in argv:
                    return subprocess.CompletedProcess(argv, 0, (argv[-1] + "\n").encode())
                return subprocess.CompletedProcess(argv, 0, b"fixture diff")
            with mock.patch.object(plan.release_verifier, "verify", return_value=True), \
                 mock.patch.object(plan.vault, "verify", return_value=True) as vault, \
                 mock.patch.object(plan.checks, "gc_root_protects", return_value=True), \
                 mock.patch.object(plan.checks, "boot_entry_present", return_value=True), \
                 mock.patch.object(plan.checks, "backup_fresh", return_value=True), \
                 mock.patch.object(plan.os.path, "realpath", side_effect=resolve), \
                 mock.patch.object(plan.os, "statvfs", return_value=disk), \
                 mock.patch.object(plan.subprocess, "run", side_effect=command) as run:
                result = plan.inspect(value, **args)
                self.assertTrue(all(status == "PASS" for status in result["checks"].values()))
                self.assertEqual(result["optionalHealth"], "UNKNOWN")
                vault.return_value = False
                wrong_host = plan.inspect(value, **args)["checks"]
                self.assertEqual(wrong_host["live-host-identity"], "FAIL")
                self.assertEqual(wrong_host["known-good-boot-entry"], "FAIL")
                vault.return_value = True
                def corrupt(argv, **kwargs):
                    if argv[0] == "nix-store" and "--verify-path" in argv and system in argv:
                        return subprocess.CompletedProcess(argv, 1, b"")
                    return command(argv, **kwargs)
                run.side_effect = corrupt
                self.assertEqual(plan.inspect(value, **args)["checks"]["candidate-closure"], "FAIL")
                def missing_known(argv, **kwargs):
                    if argv[0] == "nix-store" and "--verify-path" in argv and known in argv:
                        return subprocess.CompletedProcess(argv, 1, b"")
                    return command(argv, **kwargs)
                run.side_effect = missing_known
                self.assertEqual(plan.inspect(value, **args)["checks"]["known-good-closure"], "FAIL")


if __name__ == "__main__":
    unittest.main()
