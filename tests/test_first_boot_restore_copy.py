#!/usr/bin/env python3
"""Restore-copy fixtures write only to owned temporary directories."""

import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_restore as restore
import first_boot_restore_copy as copy


class RestoreCopy(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-copy-")
        self.root = Path(self.temp.name)
        self.staging = self.root / "stage"
        self.staging.mkdir()
        self.source = self.staging / "data"
        self.source.mkdir()
        (self.source / "file").write_text("fixture")
        self.destination = self.root / "restored"
        self.mapping = restore.plan(str(self.staging), [{"source": "data", "destination": str(self.destination),
                                                        "uid": os.getuid(), "gid": os.getgid()}])["mappings"][0]

    def tearDown(self):
        self.temp.cleanup()

    def test_directory_is_copied_to_new_target_with_explicit_ownership(self):
        copy.copy_mapping(str(self.staging), self.mapping)
        self.assertTrue(copy.matches_mapping(str(self.staging), self.mapping))
        self.assertEqual((self.destination / "file").read_text(), "fixture")
        (self.destination / "file").write_text("changed")
        self.assertFalse(copy.matches_mapping(str(self.staging), self.mapping))
        self.assertEqual((self.destination / "file").stat().st_uid, os.getuid())
        self.assertEqual((self.destination / "file").stat().st_gid, os.getgid())
        with self.assertRaises(restore.RestorePlanError):
            copy.copy_mapping(str(self.staging), self.mapping)
        self.assertEqual((self.destination / "file").read_text(), "changed")

    def test_source_change_and_symlink_are_rejected_before_publish(self):
        (self.source / "file").write_text("different")
        with self.assertRaises(restore.RestorePlanError):
            copy.copy_mapping(str(self.staging), self.mapping)
        self.assertFalse(self.destination.exists())
        (self.source / "link").symlink_to("file")
        with self.assertRaises(restore.RestorePlanError):
            copy.copy_mapping(str(self.staging), self.mapping)
        self.assertFalse(self.destination.exists())

    def test_concurrent_target_creation_is_never_overwritten(self):
        original = copy._rename_noreplace_between
        def collide(source_fd, temporary, directory, destination):
            os.mkdir(destination, dir_fd=directory)
            return original(source_fd, temporary, directory, destination)
        with mock.patch.object(copy, "_rename_noreplace_between", side_effect=collide):
            with self.assertRaises(restore.RestorePlanError):
                copy.copy_mapping(str(self.staging), self.mapping)
        self.assertTrue(self.destination.is_dir())
        self.assertEqual(list(self.destination.iterdir()), [])

    def test_tampered_temporary_copy_is_not_published(self):
        original = copy._copy_file
        def tamper(source_fd, destination_fd, name, info, uid, gid):
            original(source_fd, destination_fd, name, info, uid, gid)
            fd = os.open(name, os.O_WRONLY | os.O_TRUNC, dir_fd=destination_fd)
            try:
                os.write(fd, b"altered")
            finally:
                os.close(fd)
        with mock.patch.object(copy, "_copy_file", side_effect=tamper):
            with self.assertRaises(restore.RestorePlanError):
                copy.copy_mapping(str(self.staging), self.mapping)
        self.assertFalse(self.destination.exists())

    def test_replacing_container_name_does_not_replace_open_payload(self):
        original = copy._rename_noreplace_between
        moved = self.root / "moved-container"
        def replace_name(source_fd, payload, directory_fd, destination):
            containers = [entry.name for entry in self.root.iterdir()
                          if entry.name.startswith(".insta-nix-restore-")]
            self.assertEqual(len(containers), 1)
            os.rename(containers[0], str(moved), src_dir_fd=directory_fd)
            os.mkdir(containers[0], dir_fd=directory_fd)
            return original(source_fd, payload, directory_fd, destination)
        with mock.patch.object(copy, "_rename_noreplace_between", side_effect=replace_name):
            copy.copy_mapping(str(self.staging), self.mapping)
        self.assertEqual((self.destination / "file").read_text(), "fixture")

    def test_replaced_destination_parent_is_rejected(self):
        parent = self.root / "destination-parent"
        parent.mkdir()
        target = parent / "restored"
        mapping = restore.plan(str(self.staging), [{"source": "data", "destination": str(target),
                                                   "uid": os.getuid(), "gid": os.getgid()}])["mappings"][0]
        parent.rename(self.root / "old-parent")
        parent.mkdir()
        with self.assertRaises(restore.RestorePlanError):
            copy.copy_mapping(str(self.staging), mapping)
        self.assertFalse(target.exists())

    def test_destination_parent_moved_during_copy_is_not_published(self):
        parent = self.root / "destination-parent"
        parent.mkdir()
        target = parent / "restored"
        mapping = restore.plan(str(self.staging), [{"source": "data", "destination": str(target),
                                                   "uid": os.getuid(), "gid": os.getgid()}])["mappings"][0]
        original = copy._copy_directory

        def move_parent(*args):
            original(*args)
            parent.rename(self.root / "old-parent")
            parent.mkdir()

        with mock.patch.object(copy, "_copy_directory", side_effect=move_parent):
            with self.assertRaises(restore.RestorePlanError):
                copy.copy_mapping(str(self.staging), mapping)
        self.assertFalse(target.exists())
        self.assertFalse((self.root / "old-parent" / "restored").exists())

    def test_existing_target_with_hard_link_is_not_accepted_as_complete(self):
        copy.copy_mapping(str(self.staging), self.mapping)
        os.link(self.destination / "file", self.root / "extra-link")
        self.assertFalse(copy.matches_mapping(str(self.staging), self.mapping))

    def test_existing_target_with_wrong_ownership_is_not_complete(self):
        copy.copy_mapping(str(self.staging), self.mapping)
        wrong_uid = {**self.mapping, "uid": os.getuid() + 1}
        wrong_gid = {**self.mapping, "gid": os.getgid() + 1}
        self.assertFalse(copy.matches_mapping(str(self.staging), wrong_uid))
        self.assertFalse(copy.matches_mapping(str(self.staging), wrong_gid))

    def test_special_permission_bits_are_rejected_at_review(self):
        self.source.chmod(0o1755)
        with self.assertRaises(restore.RestorePlanError):
            restore.plan(str(self.staging), [{"source": "data", "destination": str(self.destination),
                                             "uid": os.getuid(), "gid": os.getgid()}])
        self.assertFalse(self.destination.exists())

    def test_nested_symlink_is_preserved_without_following(self):
        (self.source / "link").symlink_to("../../outside")
        mapping = restore.plan(str(self.staging), [{"source": "data", "destination": str(self.destination),
                                                   "uid": os.getuid(), "gid": os.getgid()}])["mappings"][0]
        self.assertEqual(mapping["symlinks"], [{"path": "link", "target": "../../outside"}])
        copy.copy_mapping(str(self.staging), mapping)
        self.assertTrue((self.destination / "link").is_symlink())
        self.assertEqual(os.readlink(self.destination / "link"), "../../outside")
        self.assertTrue(copy.matches_mapping(str(self.staging), mapping))


if __name__ == "__main__":
    unittest.main()
