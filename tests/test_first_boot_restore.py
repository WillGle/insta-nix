#!/usr/bin/env python3
"""Review-only restore planning using synthetic files."""

import os
import json
from pathlib import Path
import subprocess
import sqlite3
from contextlib import closing
import sys
import tempfile
import unittest
from unittest import mock
import errno

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_restore as restore
import first_boot_restore_plan as restore_plan


class RestorePlan(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-restore-")
        self.base = Path(self.temp.name)
        self.staging = self.base / "staging"
        self.destination = self.base / "destination"
        self.staging.mkdir()
        self.destination.mkdir()
        (self.staging / "data").mkdir()
        (self.staging / "data" / "file").write_text("fixture")
        self.mapping = {"source": "data", "destination": str(self.destination / "data"),
                        "uid": os.getuid(), "gid": os.getgid()}

    def tearDown(self):
        self.temp.cleanup()

    def test_review_reports_existing_target_without_writing(self):
        report = restore.plan(str(self.staging), [self.mapping])
        self.assertFalse(report["approved"])
        self.assertEqual(report["mappings"][0]["status"], "available")
        self.assertFalse((self.destination / "data").exists())
        (self.destination / "data").write_text("existing")
        self.assertEqual(restore.plan(str(self.staging), [self.mapping])["mappings"][0]["status"], "conflict")
        self.assertEqual((self.destination / "data").read_text(), "existing")

    def test_rejects_traversal_symlinks_and_invalid_ownership(self):
        for changed in ({"source": "../destination"}, {"uid": -1}, {"gid": True},
                        {"destination": str(self.staging / "new")}):
            with self.subTest(changed=changed), self.assertRaises(restore.RestorePlanError):
                restore.plan(str(self.staging), [{**self.mapping, **changed}])
        (self.staging / "link").symlink_to(self.destination)
        with self.assertRaises(restore.RestorePlanError):
            restore.plan(str(self.staging), [{**self.mapping, "source": "link"}])

    def test_rejects_duplicate_destinations(self):
        with self.assertRaises(restore.RestorePlanError):
            restore.plan(str(self.staging), [self.mapping, self.mapping])

    def test_unpreservable_metadata_is_rejected(self):
        original = self.staging / "data" / "file"
        os.link(original, self.staging / "data" / "second-link")
        with self.assertRaisesRegex(restore.RestorePlanError, "hard links"):
            restore.plan(str(self.staging), [self.mapping])
        (self.staging / "data" / "second-link").unlink()
        with mock.patch.object(restore.os, "listxattr", return_value=["user.fixture"]):
            with self.assertRaisesRegex(restore.RestorePlanError, "extended attributes"):
                restore.plan(str(self.staging), [self.mapping])

    def test_unsupported_xattrs_are_treated_as_absent(self):
        with mock.patch.object(
            restore.os,
            "listxattr",
            side_effect=OSError(errno.ENOTSUP, "operation not supported"),
        ):
            report = restore.plan(str(self.staging), [self.mapping])
        self.assertFalse(report["approved"])
        self.assertEqual(report["mappings"][0]["status"], "available")

    def test_preview_digest_changes_when_content_changes(self):
        before = restore.plan(str(self.staging), [self.mapping])["mappings"][0]["sourceSha256"]
        (self.staging / "data" / "file").write_text("changed")
        after = restore.plan(str(self.staging), [self.mapping])["mappings"][0]["sourceSha256"]
        self.assertNotEqual(before, after)

    def test_directory_change_during_fingerprint_is_rejected(self):
        real_walk = os.walk
        def changing_walk(*args, **kwargs):
            for root, dirs, files in real_walk(*args, **kwargs):
                (self.staging / "data" / "late-file").write_text("fixture")
                yield root, dirs, files
        with mock.patch.object(restore.os, "walk", side_effect=changing_walk):
            with self.assertRaisesRegex(restore.RestorePlanError, "directory changed"):
                restore.plan(str(self.staging), [self.mapping])

    def test_cli_reports_conflicts_without_creating_or_replacing_files(self):
        manifest = self.base / "manifest.json"
        manifest.write_text(json.dumps({"schema": 1, "staging": str(self.staging), "mappings": [self.mapping]}))
        command = [sys.executable, str(Path(__file__).resolve().parents[1] / "install/first_boot_restore_plan.py"), str(manifest)]
        result = subprocess.run(command, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["stagingVerification"], "not-checked")
        (self.destination / "data").write_text("existing")
        result = subprocess.run(command, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual((self.destination / "data").read_text(), "existing")
        manifest.write_text('{"schema":1,"schema":1,"staging":"/tmp","mappings":[]}')
        result = subprocess.run(command, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 2)

    def test_cli_checks_only_explicitly_mapped_sqlite_exports(self):
        database = self.staging / "data" / "example.sqlite"
        with closing(sqlite3.connect(database)) as connection, connection:
            connection.execute("CREATE TABLE sample (id INTEGER)")
        manifest = self.base / "manifest.json"
        command = [sys.executable, str(Path(__file__).resolve().parents[1] / "install/first_boot_restore_plan.py"), str(manifest)]
        data = {"schema": 1, "staging": str(self.staging), "mappings": [self.mapping],
                "sqlite": ["data/example.sqlite"]}
        manifest.write_text(json.dumps(data))
        result = subprocess.run(command, capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["sqliteChecks"][0]["integrity"], "ok")
        data["sqlite"] = []
        manifest.write_text(json.dumps(data))
        self.assertEqual(subprocess.run(command, capture_output=True, check=False).returncode, 2)
        data["sqlite"] = ["unmapped.sqlite"]
        manifest.write_text(json.dumps(data))
        self.assertEqual(subprocess.run(command, capture_output=True, check=False).returncode, 2)
        data["sqlite"] = ["data/example.sqlite"]
        manifest.write_text(json.dumps(data))
        database.write_bytes(b"corrupt")
        self.assertEqual(subprocess.run(command, capture_output=True, check=False).returncode, 2)

    def test_review_digest_binds_snapshot_and_staged_content(self):
        manifest = self.base / "manifest.json"
        command = [sys.executable, str(Path(__file__).resolve().parents[1] / "install/first_boot_restore_plan.py"), str(manifest)]
        data = {"schema": 1, "staging": str(self.staging), "mappings": [self.mapping], "snapshot": "a" * 64}
        def review():
            manifest.write_text(json.dumps(data))
            result = subprocess.run(command, capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            return json.loads(result.stdout)["reviewSha256"]
        first = review()
        data["snapshot"] = "b" * 64
        self.assertNotEqual(first, review())
        data["snapshot"] = "a" * 64
        (self.staging / "data" / "file").write_text("changed")
        self.assertNotEqual(first, review())
        data["snapshot"] = "latest"
        manifest.write_text(json.dumps(data))
        self.assertEqual(subprocess.run(command, capture_output=True, check=False).returncode, 2)

    def test_review_digest_changes_when_restore_code_changes(self):
        manifest = self.base / "manifest.json"
        manifest.write_text(json.dumps({"schema": 1, "staging": str(self.staging), "mappings": [self.mapping]}))
        with mock.patch.object(restore_plan.first_boot_version, "code_digest", return_value=b"old"):
            old = restore_plan.make_plan(str(manifest))["reviewSha256"]
        with mock.patch.object(restore_plan.first_boot_version, "code_digest", return_value=b"new"):
            self.assertNotEqual(old, restore_plan.make_plan(str(manifest))["reviewSha256"])


if __name__ == "__main__":
    unittest.main()
