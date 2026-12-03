#!/usr/bin/env python3
"""Disposable tests for journal safety, with no installer or block devices."""
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
spec = importlib.util.spec_from_file_location(
    "orchestration_state", Path(__file__).resolve().parents[1] / "install/orchestration_state.py"
)
state = importlib.util.module_from_spec(spec)
spec.loader.exec_module(state)


def binding():
    return {"releaseSha": "a" * 40, "stableTag": "stable-fixture",
            "manifestSha256": "b" * 64, "inventorySha256": "c" * 64,
            "diskById": "/dev/disk/by-id/fixture-disk", "diskSerial": "fixture",
            "profile": "laptop-base", "backupApproval": "fixture-approved",
            "sshHost": "fixture-host", "sshUser": "operator", "sshPort": 2222,
            "knownHostsSha256": "d" * 64, "remoteBundle": "/var/lib/release", "reconnectTimeout": 300,
            "trustAnchorSha256": "e" * 64, "signerIdentity": "fixture"}


def complete_through_authorization():
    current = state.new_state(binding())
    for phase in state.PHASES[:4]:
        if current["phase"] != phase:
            current = state.transition(current, phase, "started")
        current = state.transition(current, phase, "complete")
    return current


class Transitions(unittest.TestCase):
    def test_prepare_requires_matching_fresh_approval_and_never_starts_on_resume(self):
        current = complete_through_authorization()
        approval = {"operationId": current["operationId"], "diskSerial": "fixture",
                    "manifestSha256": "b" * 64}
        with self.assertRaises(state.JournalError):
            state.transition(current, "prepare", "started")
        with self.assertRaises(state.JournalError):
            state.transition(current, "prepare", "started", approval={**approval, "diskSerial": "other"})
        with self.assertRaises(state.JournalError):
            state.transition(current, "prepare", "started", resume=True, approval=approval)
        prepared = state.transition(current, "prepare", "started", approval=approval)
        with self.assertRaises(state.JournalError):
            state.transition(prepared, "prepare", "complete", resume=True)
        with self.assertRaises(state.JournalError):
            state.transition(prepared, "preflight", "started")

    def test_cannot_skip_phase_or_reopen_failed_phase(self):
        current = state.new_state(binding())
        with self.assertRaises(state.JournalError):
            state.transition(current, "prepare", "started")
        failed = state.transition(current, "plan", "failed")
        with self.assertRaises(state.JournalError):
            state.transition(failed, "plan", "started")
        with self.assertRaises(state.JournalError):
            state.transition(failed, "release", "started")

    def test_completed_authorization_can_only_be_reopened_explicitly(self):
        authorized = complete_through_authorization()
        with self.assertRaises(state.JournalError):
            state.transition(authorized, "authorization", "started")
        with self.assertRaises(state.JournalError):
            state.transition(authorized, "authorization", "started", resume=True, reauthorize=True)
        reopened = state.transition(authorized, "authorization", "started", reauthorize=True)
        self.assertEqual((reopened["phase"], reopened["result"]), ("authorization", "started"))

    def test_invalid_binding_and_unknown_fields_rejected(self):
        for changed in ({"releaseSha": "wrong"}, {"diskById": "/dev/sda"},
                        {"manifestSha256": "x" * 64}, {"profile": "laptop"}):
            with self.subTest(changed=changed), self.assertRaises(state.JournalError):
                state.new_state({**binding(), **changed})
        current = state.new_state(binding())
        with self.assertRaises(state.JournalError):
            state.validate_state({**current, "unexpected": True})

    def test_stable_tag_conventions_are_explicit_and_exact(self):
        for tag in ("stable-2026.12.02", "release-stable-fixture"):
            with self.subTest(tag=tag):
                self.assertEqual(state.new_state({**binding(), "stableTag": tag})["binding"]["stableTag"], tag)
        for tag in ("main", "unstable-fixture", "release-stable-", "release-stable-../bad"):
            with self.subTest(tag=tag), self.assertRaises(state.JournalError):
                state.new_state({**binding(), "stableTag": tag})


class Journal(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d04-journal-")
        self.directory = Path(self.temp.name)
        os.chmod(self.directory, 0o700)

    def tearDown(self):
        self.temp.cleanup()

    def test_atomic_round_trip_and_immutable_binding(self):
        initial = state.new_state(binding())
        with state.locked_directory(self.directory) as directory:
            state.write_state(directory, initial)
            self.assertEqual(state.read_state(directory), initial)
            self.assertEqual((self.directory / "journal.json").stat().st_mode & 0o777, 0o600)
            next_state = state.transition(initial, "plan", "complete")
            altered = {**next_state, "binding": {**binding(), "diskSerial": "other"}}
            with self.assertRaises(state.JournalError):
                state.write_state(directory, altered, expected=initial)
            state.write_state(directory, next_state, expected=initial)
            with self.assertRaises(state.JournalError):
                state.write_state(directory, next_state, expected=initial)
            self.assertEqual(state.read_state(directory), next_state)

    def test_each_phase_boundary_is_durable_when_reopened(self):
        current = state.new_state(binding())
        with state.locked_directory(self.directory) as directory:
            state.write_state(directory, current)
        for phase in state.PHASES:
            if current["phase"] != phase:
                approval = None
                if phase == "prepare":
                    approval = {"operationId": current["operationId"],
                                "diskSerial": current["binding"]["diskSerial"],
                                "manifestSha256": current["binding"]["manifestSha256"]}
                with state.locked_directory(self.directory) as directory:
                    self.assertEqual(state.read_state(directory), current)
                    following = state.transition(current, phase, "started", approval=approval)
                    state.write_state(directory, following, expected=current, approval=approval)
                    current = following
            with state.locked_directory(self.directory) as directory:
                self.assertEqual(state.read_state(directory), current)
                self.assertEqual((current["phase"], current["result"]), (phase, "started"))
                following = state.transition(current, phase, "complete")
                state.write_state(directory, following, expected=current)
                current = following
            with state.locked_directory(self.directory) as directory:
                self.assertEqual(state.read_state(directory), current)
                self.assertEqual((current["phase"], current["result"]), (phase, "complete"))

    def test_interrupted_journal_write_keeps_prior_state_before_replace(self):
        current = state.new_state(binding())
        following = state.transition(current, "plan", "complete")
        with state.locked_directory(self.directory) as directory:
            state.write_state(directory, current)
            for operation in ("fsync", "replace"):
                with self.subTest(operation=operation), \
                     mock.patch.object(state.os, operation, side_effect=OSError("fixture interruption")):
                    with self.assertRaises(OSError):
                        state.write_state(directory, following, expected=current)
                self.assertEqual(state.read_state(directory), current)
                self.assertEqual({path.name for path in self.directory.iterdir()}, {"lock", "journal.json"})

    def test_directory_fsync_failure_after_replace_leaves_readable_new_state(self):
        current = state.new_state(binding())
        following = state.transition(current, "plan", "complete")
        with state.locked_directory(self.directory) as directory:
            state.write_state(directory, current)
            real_fsync = os.fsync
            calls = 0
            def fail_directory_sync(fd):
                nonlocal calls
                calls += 1
                if calls == 2:
                    raise OSError("fixture directory fsync failure")
                return real_fsync(fd)
            with mock.patch.object(state.os, "fsync", side_effect=fail_directory_sync):
                with self.assertRaises(OSError):
                    state.write_state(directory, following, expected=current)
            self.assertEqual(state.read_state(directory), following)
            with self.assertRaises(state.JournalError):
                state.write_state(directory, following, expected=current)

    def test_read_status_has_no_lock_side_effect_and_rejects_bad_binding(self):
        journal = self.directory / "journal.json"
        current = state.new_state(binding())
        journal.write_text(json.dumps(current))
        os.chmod(journal, 0o600)
        self.assertEqual(state.read_status(journal), current)
        self.assertEqual({p.name for p in self.directory.iterdir()}, {"journal.json"})
        current["binding"]["diskById"] = "/dev/sda"
        journal.write_text(json.dumps(current))
        with self.assertRaises(state.JournalError):
            state.read_status(journal)

    def test_corrupt_duplicate_and_unsafe_journals_are_rejected(self):
        journal = self.directory / "journal.json"
        with state.locked_directory(self.directory) as directory:
            journal.write_text('{"schema":1,"schema":1}')
            os.chmod(journal, 0o600)
            with self.assertRaises(state.JournalError):
                state.read_state(directory)
            journal.write_text(json.dumps(state.new_state(binding())))
            os.chmod(journal, 0o644)
            with self.assertRaises(state.JournalError):
                state.read_state(directory)

    def test_fifo_journal_is_rejected_without_blocking_open(self):
        journal = self.directory / "journal.json"
        os.mkfifo(journal, 0o600)
        original_open = state.os.open
        def check_open(path, flags, *args, **kwargs):
            if path == "journal.json":
                self.assertTrue(flags & os.O_NONBLOCK)
            return original_open(path, flags, *args, **kwargs)
        with state.locked_directory(self.directory) as directory, \
             mock.patch.object(state.os, "open", side_effect=check_open):
            with self.assertRaises(state.JournalError):
                state.read_state(directory)

    def test_lock_contention_and_symlinks_fail_closed(self):
        lock_path = self.directory / "lock"
        fd = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with self.assertRaises(state.JournalError), state.locked_directory(self.directory):
                pass
        finally:
            os.close(fd)
        link = self.directory.parent / (self.directory.name + "-link")
        link.symlink_to(self.directory, target_is_directory=True)
        try:
            with self.assertRaises(state.JournalError), state.locked_directory(link):
                pass
        finally:
            link.unlink()

    def test_fifo_lock_is_rejected(self):
        os.mkfifo(self.directory / "lock", 0o600)
        with self.assertRaises(state.JournalError), state.locked_directory(self.directory):
            pass


if __name__ == "__main__":
    unittest.main()
