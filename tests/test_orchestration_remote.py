#!/usr/bin/env python3
"""Strict reconnect fixtures; no network or real credentials are used."""
import hashlib
from pathlib import Path
import random
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import orchestration_remote as remote


class _FakeClock:
    def __init__(self, now):
        self.now = now
        self.sleeps = []

    def monotonic(self):
        return self.now

    def sleep(self, delay):
        self.sleeps.append(delay)
        self.now += delay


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

    def test_generated_backoff_and_deadline_properties(self):
        rng = random.Random(0xD04)
        for _ in range(250):
            attempt = rng.randrange(0, 40)
            remaining = rng.uniform(0.001, 60.0)
            jitter = rng.random()
            ceiling = min(remote.BACKOFF_CAP,
                          remote.BACKOFF_BASE * 2 ** min(attempt, 30))
            expected = min(remaining, ceiling * (0.5 + 0.5 * jitter))
            delay = remote._retry_delay(attempt, remaining, jitter)
            self.assertAlmostEqual(delay, expected)
            self.assertGreater(delay, 0.0)
            self.assertLessEqual(delay, remaining)
            self.assertLessEqual(delay, remote.BACKOFF_CAP)
            self.assertGreaterEqual(delay, min(remaining, 0.5))

        failure = subprocess.CompletedProcess([], 255, b"", b"connection refused")
        for _ in range(40):
            timeout = rng.randint(1, 30)
            start = rng.uniform(0.0, 1000.0)
            clock = _FakeClock(start)
            jitters = [rng.random() for _ in range(200)]
            with mock.patch.object(remote.time, "monotonic", new=clock.monotonic), \
                 mock.patch.object(remote.time, "sleep", new=clock.sleep), \
                 mock.patch.object(remote.random, "random", side_effect=jitters), \
                 mock.patch.object(remote.subprocess, "run", return_value=failure) as run:
                with self.assertRaisesRegex(remote.RemoteError, "timed out"):
                    remote.reconnect_and_verify(**{**self.args, "timeout": timeout})
            self.assertEqual(run.call_count, len(clock.sleeps))
            elapsed = 0.0
            for delay in clock.sleeps:
                self.assertGreater(delay, 0.0)
                self.assertLessEqual(delay, timeout - elapsed + 1e-9)
                elapsed += delay
            self.assertLessEqual(clock.now, start + timeout + 1e-9)
            self.assertLessEqual(elapsed, timeout + 1e-9)

    def test_golden_retry_sequence_finishes_or_fails_closed(self):
        transient = subprocess.CompletedProcess([], 255, b"", b"connection refused")
        success = subprocess.CompletedProcess([], 0, b"", b"")
        fatal = subprocess.CompletedProcess([], 255, b"", b"Bad configuration option: Fixture")
        cases = (
            ("finish", [transient, transient, success], [0.0, 1.0], [0.5, 2.0]),
            ("terminal", [transient, fatal], [0.0], [0.5]),
        )
        for name, results, jitters, expected_sleeps in cases:
            with self.subTest(case=name):
                clock = _FakeClock(100.0)
                with mock.patch.object(remote.time, "monotonic", new=clock.monotonic), \
                     mock.patch.object(remote.time, "sleep", new=clock.sleep), \
                     mock.patch.object(remote.random, "random", side_effect=jitters), \
                     mock.patch.object(remote.subprocess, "run", side_effect=results) as run:
                    if name == "finish":
                        remote.reconnect_and_verify(**self.args)
                    else:
                        with self.assertRaisesRegex(remote.RemoteError, "configuration or key"):
                            remote.reconnect_and_verify(**self.args)
                self.assertEqual(clock.sleeps, expected_sleeps)
                self.assertEqual(run.call_count, len(results))


if __name__ == "__main__":
    unittest.main()
