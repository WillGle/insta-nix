import contextlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "install"))

import known_good_root as root


class KnownGoodRootTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.directory = Path(self.temporary.name)
        self.current = self.directory / "known-good"
        self.previous = self.directory / "known-good.previous"
        self.patches = [
            mock.patch.object(root, "CURRENT", self.current),
            mock.patch.object(root, "PREVIOUS", self.previous),
        ]
        for patch in self.patches:
            patch.start()

    def tearDown(self):
        for patch in reversed(self.patches):
            patch.stop()
        self.temporary.cleanup()

    def test_plan_reports_create_unchanged_and_rotate(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        with mock.patch.object(root, "validate_system", return_value=system):
            self.assertEqual(root.plan(system)["action"], "create")
            self.current.symlink_to(system)
            self.assertEqual(root.plan(system)["action"], "unchanged")
            second = "/nix/store/" + "b" * 32 + "-nixos-system-fixture"
            self.assertEqual(root.plan(second)["action"], "rotate")
            self.assertEqual(json.loads(json.dumps(root.plan(second)))["writes"], "none")

    def test_link_target_rejects_regular_file_and_traversal(self):
        self.current.write_text("not a link")
        with self.assertRaises(root.RootError):
            root._link_target(self.current)
        self.current.unlink()
        self.current.symlink_to("/tmp/outside")
        with self.assertRaises(root.RootError):
            root._link_target(self.current)

    def test_apply_requires_root(self):
        with mock.patch.object(os, "geteuid", return_value=1000):
            with self.assertRaises(root.RootError):
                root.apply("/nix/store/" + "a" * 32 + "-nixos-system-fixture")

    def test_invalid_system_paths_fail_before_nix_commands(self):
        for value in ("/tmp/fixture", "/nix/store/short", "/nix/store/" + "a" * 32 + "-x/nested"):
            with self.subTest(value=value):
                with self.assertRaises(root.RootError):
                    root.validate_system(value)

    def test_environment_is_bounded(self):
        self.assertEqual(root._environment()["LC_ALL"], "C")
        self.assertNotIn("SSH_AUTH_SOCK", root._environment())


if __name__ == "__main__":
    unittest.main()
