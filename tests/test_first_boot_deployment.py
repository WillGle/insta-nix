#!/usr/bin/env python3
"""Deployment verification uses synthetic metadata and a mocked verifier."""
import hashlib
import contextlib
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_deployment as deployment


class DeploymentVerification(unittest.TestCase):
    def test_signed_release_must_match_active_and_booted_generation(self):
        with tempfile.TemporaryDirectory(prefix="d05-release-") as directory:
            bundle = Path(directory)
            system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
            release = ("b" * 40 + "\nlaptop\n" + system + "\nroot\nesp\nvault\n").encode()
            (bundle / "release").write_bytes(release)
            inventory = b'{"fixture":true}'
            (bundle / "inventory.json").write_bytes(inventory)
            checksums = (hashlib.sha256(release).hexdigest().encode() + b"  release\n"
                         + hashlib.sha256(inventory).hexdigest().encode() + b"  inventory.json\n")
            (bundle / "SHA256SUMS").write_bytes(checksums)
            args = dict(bundle=directory, manifest_digest=hashlib.sha256(checksums).hexdigest(),
                        trust_anchor="/fixture/key", trust_anchor_digest="c" * 64,
                        identity="fixture", revision="b" * 40, tag="fixture", profile="laptop",
                        expected_inventory_digest=hashlib.sha256(inventory).hexdigest())
            with mock.patch.object(deployment.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as verifier, \
                 mock.patch.object(deployment, "_system_paths_match", return_value=True):
                self.assertTrue(deployment.verify(**args))
                command = verifier.call_args.args[0]
                self.assertIn("--signed", command)
                self.assertNotIn("--legacy-digest-only", command)
                self.assertEqual(command[command.index("--expected-sha") + 1], "b" * 40)
                (bundle / "release").write_bytes(release + b"tampered")
                self.assertFalse(deployment.verify(**args))
            (bundle / "release").write_bytes(release)
            with mock.patch.object(deployment.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)), \
                 mock.patch.object(deployment, "_system_paths_match", return_value=True):
                (bundle / "inventory.json").write_bytes(b'{"fixture":false}')
                self.assertFalse(deployment.verify(**args))
                (bundle / "inventory.json").write_bytes(inventory)
                self.assertFalse(deployment.verify(**{**args, "expected_system": "/nix/store/" + "e" * 32 + "-nixos-system-other"}))
                self.assertFalse(deployment.verify(**{**args, "expected_inventory_digest": "f" * 64}))
            with mock.patch.object(deployment.subprocess, "run", return_value=subprocess.CompletedProcess([], 1)):
                self.assertFalse(deployment.verify(**args))
            with mock.patch.object(deployment.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)), \
                 mock.patch.object(deployment, "_system_paths_match", return_value=False):
                self.assertFalse(deployment.verify(**args))

    def test_booted_and_active_paths_both_must_match(self):
        with mock.patch.object(deployment.os.path, "realpath", side_effect=["/approved", "/different"]):
            self.assertFalse(deployment._system_paths_match("/approved"))

    def test_recording_requires_current_release_and_never_activates(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        arguments = {"state-dir": "/fixture/state", "expected-base": system,
                     "approved-system": system, "bundle": "/fixture/bundle", "manifest-digest": "b" * 64,
                     "trust-anchor": "/fixture/key", "trust-anchor-digest": "c" * 64, "identity": "fixture",
                     "revision": "d" * 40, "tag": "fixture", "profile": "laptop", "secret-manifest": "/fixture/secrets",
                     "secret-checker": "/fixture/checker", "inventory": "/fixture/inventory",
                     "inventory-sha256": "e" * 64, "disk-by-id": "/dev/disk/by-id/fixture", "disk-serial": "fixture"}
        argv = [part for key, value in arguments.items() for part in ("--" + key, value)]
        def journal(_directory, task, _digest, **kwargs):
            self.assertEqual(task, "deployment")
            self.assertEqual(set(kwargs["prerequisites"]), {"base", "secrets", "vault"})
            self.assertFalse(kwargs["verify"]())
            with self.assertRaises(deployment.state.StateError):
                kwargs["apply"]()
            raise deployment.state.StateError("not verified")
        with mock.patch.object(deployment.secrets, "manifest_bytes", return_value=b"fixture"), \
             mock.patch.object(deployment.secrets, "input_digest", return_value="a" * 64), \
             mock.patch.object(deployment.vault, "read_inventory"), \
             mock.patch.object(deployment.vault, "input_digest", return_value="b" * 64), \
             mock.patch.object(deployment.base, "input_digest", return_value="c" * 64), \
             mock.patch.object(deployment, "verify", return_value=False), \
             mock.patch.object(deployment.step, "run_step", side_effect=journal), \
             contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(deployment.main(argv), 1)


if __name__ == "__main__":
    unittest.main()
