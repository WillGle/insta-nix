#!/usr/bin/env python3
"""SQLite staged export checks operate only on synthetic fixture data."""

import sqlite3
from contextlib import closing
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_integrity as integrity


class SQLiteIntegrity(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-sqlite-")
        self.directory = Path(self.temp.name)
        self.db = self.directory / "fixture.sqlite"
        with closing(sqlite3.connect(self.db)) as connection, connection:
            connection.execute("CREATE TABLE fixture (value TEXT)")
            connection.execute("INSERT INTO fixture VALUES ('synthetic')")

    def tearDown(self):
        self.temp.cleanup()

    def test_offline_export_is_checked_without_modification(self):
        before = self.db.read_bytes()
        result = integrity.verify_sqlite(str(self.directory), self.db.name)
        self.assertEqual(result["integrity"], "ok")
        self.assertEqual(result["snapshotProvenance"], "not-checked")
        self.assertFalse(result["approved"])
        self.assertEqual(before, self.db.read_bytes())
        self.assertEqual({p.name for p in self.directory.iterdir()}, {self.db.name})

    def test_sidecars_corruption_and_escape_are_rejected(self):
        sidecar = Path(str(self.db) + "-wal")
        sidecar.write_bytes(b"uncommitted")
        with self.assertRaises(integrity.RestorePlanError):
            integrity.verify_sqlite(str(self.directory), self.db.name)
        sidecar.unlink()
        self.db.write_bytes(b"not sqlite")
        with self.assertRaises(integrity.RestorePlanError):
            integrity.verify_sqlite(str(self.directory), self.db.name)
        with self.assertRaises(integrity.RestorePlanError):
            integrity.verify_sqlite(str(self.directory), "../outside")


if __name__ == "__main__":
    unittest.main()
