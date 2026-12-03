#!/usr/bin/env python3
"""Strict reconnect fixtures; no network or real credentials are used."""
import hashlib
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import orchestration_remote as remote


class Reconnect(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d04-ssh-")
        self.known_hosts = Path(self.temp.name) / "known_hosts"
        self.known_hosts.write_text("fixture-host ssh-ed25519 synthetic-public-key\n")
        self.digest = hashlib.sha256(self.known_hosts.read_bytes()).hexdigest()
        self.args = {"host": "fixture-host", "user": "operator", "port": 2222,
                     "remote_bundle": "/var/lib/insta-nix/release", "manifest_sha256": "a" * 64,
                     "inventory_sha256": "c" * 64, "disk_by_id": "/dev/disk/by-id/fixture",
                     "disk_serial": "fixture-serial", "release_sha": "a" * 40,
                     "known_hosts": str(self.known_hosts), "known_hosts_sha256": self.digest, "timeout": 10}

    def tearDown(self):
        self.temp.cleanup()

    def test_success_uses_strict_pinned_ssh_and_fixed_verification_script(self):
        with mock.patch.object(remote.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"", b"")) as run:
            remote.reconnect_and_verify(**self.args)
        command = run.call_args.args[0]
        self.assertIn("StrictHostKeyChecking=yes", command)
        self.assertIn("UserKnownHostsFile=" + str(self.known_hosts), command)
        self.assertIn("BatchMode=yes", command)
        self.assertIn("--verify", run.call_args.kwargs["input"].decode())
        script = run.call_args.kwargs["input"].decode()
        self.assertIn("check-booted-disk", script)
        self.assertIn("sha256sum", script)
        self.assertIn("git -c safe.directory=/etc/nixos -C /etc/nixos rev-parse HEAD", script)
        self.assertIn("git -c safe.directory=/etc/nixos -C /etc/nixos status --porcelain", script)
        self.assertIn(self.args["release_sha"], command[-1])
        self.assertIn(self.args["inventory_sha256"], command[-1])
        self.assertIn(self.args["disk_by_id"], command[-1])
        self.assertIn(self.args["disk_serial"], command[-1])
        self.assertNotIn("StrictHostKeyChecking=no", command)

    def test_mismatched_pin_and_unsafe_path_never_start_ssh(self):
        with mock.patch.object(remote.subprocess, "run") as run:
            with self.assertRaises(remote.RemoteError):
                remote.reconnect_and_verify(**{**self.args, "known_hosts_sha256": "b" * 64})
            with self.assertRaises(remote.RemoteError):
                remote.reconnect_and_verify(**{**self.args, "remote_bundle": "/tmp/../evil"})
            with self.assertRaises(remote.RemoteError):
                remote.reconnect_and_verify(**{**self.args, "inventory_sha256": "bad"})
            with self.assertRaises(remote.RemoteError):
                remote.reconnect_and_verify(**{**self.args, "release_sha": "bad"})
            run.assert_not_called()

    def test_host_key_mismatch_and_remote_health_failure_stop(self):
        for result in (subprocess.CompletedProcess([], 255, b"", b"Host key verification failed"),
                       subprocess.CompletedProcess([], 1, b"", b"failed units")):
            with self.subTest(status=result.returncode), mock.patch.object(remote.subprocess, "run", return_value=result) as run:
                with self.assertRaises(remote.RemoteError):
                    remote.reconnect_and_verify(**self.args)
                run.assert_called_once()

    def test_serial_is_passed_as_one_ssh_argument(self):
        serial = "disk 'quoted' ; touch /tmp/never-run"
        with mock.patch.object(remote.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"", b"")) as run:
            remote.reconnect_and_verify(**{**self.args, "disk_serial": serial})
        remote_command = shlex.split(run.call_args.args[0][-1])
        self.assertEqual(remote_command[-2], serial)
        self.assertEqual(len(remote_command), 9)

    def test_unreachable_host_has_bounded_timeout(self):
        failure = subprocess.CompletedProcess([], 255, b"", b"connection refused")
        with mock.patch.object(remote.subprocess, "run", return_value=failure), \
             mock.patch.object(remote.time, "monotonic", side_effect=[0, 0, 2, 11]), \
             mock.patch.object(remote.time, "sleep"):
            with self.assertRaisesRegex(remote.RemoteError, "timed out"):
                remote.reconnect_and_verify(**self.args)


if __name__ == "__main__":
    unittest.main()
