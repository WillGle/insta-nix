#!/usr/bin/env python3
"""First-boot staged restore workflow uses fixture-only files and mocks."""

import os
import contextlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_restore as restore
import first_boot_stage_workflow as workflow
import first_boot_state as state
import first_boot_restore_plan as plan
import first_boot_restore_apply as apply_restore
import first_boot_restore_copy as restore_copy


class StageWorkflow(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d05-workflow-")
        self.root = Path(self.temp.name)
        self.state_dir = self.root / "state"
        self.state_dir.mkdir(mode=0o700)
        self.target = self.root / "stage"
        with state.locked_directory(self.state_dir) as fd:
            current = state.read(fd)
            for task, digest in (("secrets", "a" * 64), ("vault", "b" * 64)):
                current = state.update(fd, current, task, digest, "started")
                current = state.update(fd, current, task, digest, "complete")
        self.args = {"state_dir": str(self.state_dir),
                     "data_tool": "/nix/store/" + "c" * 32 + "-fixture/bin/insta-nix-data",
                     "snapshot": "d" * 64, "destination": str(self.target),
                     "environment": {"INSTA_NIX_BACKUP_REPOSITORY_ID": "e" * 64},
                     "prerequisites": {"secrets": ("a" * 64, lambda: True), "vault": ("b" * 64, lambda: True)}}
        self.live_check = mock.patch.object(apply_restore, "live_prerequisites", return_value=True)
        self.live_check.start()
        self.addCleanup(self.live_check.stop)
        self.apply_options = ["--expected-system", "fixture", "--secret-manifest", "fixture",
                              "--secret-checker", "fixture", "--inventory", "fixture",
                              "--inventory-sha256", "fixture", "--disk-by-id", "fixture",
                              "--disk-serial", "fixture"]

    def tearDown(self):
        self.temp.cleanup()

    def fake_stage(self, **kwargs):
        self.target.mkdir()
        (self.target / "file").write_text("fixture")
        return {"schema": 1, "snapshot": kwargs["snapshot"], "staging": kwargs["destination"],
                "verification": "restic-restore-verify", "approved": False,
                "stagingSha256": restore._inspect_tree(self.target, allow_symlinks=True)}

    def test_receipt_allows_retry_without_repeating_restore(self):
        with mock.patch.object(workflow.staging, "stage", side_effect=self.fake_stage) as run:
            self.assertEqual(workflow.run(**self.args), "complete")
            self.assertEqual(workflow.run(**self.args), "already-complete")
            run.assert_called_once()
        self.assertEqual((self.state_dir / "restore-stage.json").stat().st_mode & 0o777, 0o600)
        evidence = workflow.verified_receipt(str(self.state_dir), "d" * 64, str(self.target))
        self.assertEqual(evidence["repositoryId"], "e" * 64)
        with self.assertRaises(state.StateError):
            workflow.verified_receipt(str(self.state_dir), "f" * 64, str(self.target))
        (self.target / "file").write_text("changed")
        with self.assertRaises(state.StateError):
            workflow.verified_receipt(str(self.state_dir), "d" * 64, str(self.target))

    def test_staging_receipt_requires_same_implementation_version(self):
        with mock.patch.object(workflow.staging, "stage", side_effect=self.fake_stage), \
             mock.patch.object(workflow.first_boot_version, "code_digest", return_value=b"v1"):
            workflow.run(**self.args)
        with mock.patch.object(workflow.first_boot_version, "code_digest", return_value=b"v2"):
            with self.assertRaises(state.StateError):
                workflow.verified_receipt(str(self.state_dir), "d" * 64, str(self.target))

    def test_missing_prerequisite_or_changed_staging_cannot_complete(self):
        with mock.patch.object(workflow.staging, "stage", side_effect=self.fake_stage) as run:
            bad = {**self.args, "prerequisites": {"secrets": ("a" * 64, lambda: False), "vault": ("b" * 64, lambda: True)}}
            with self.assertRaises(state.StateError):
                workflow.run(**bad)
            run.assert_not_called()
            with state.locked_directory(self.state_dir) as fd:
                current = state.read(fd)
                current = state.update(fd, current, "secrets", "a" * 64, "started")
                state.update(fd, current, "secrets", "a" * 64, "complete")
            workflow.run(**self.args)
            (self.target / "file").write_text("changed")
            run.side_effect = restore.RestorePlanError("existing staging")
            with self.assertRaises(restore.RestorePlanError):
                workflow.run(**self.args)
        with state.locked_directory(self.state_dir) as fd:
            self.assertEqual(state.read(fd)["tasks"]["restore-stage"]["status"], "failed")

    def test_review_approval_requires_exact_current_digest_and_verified_stage(self):
        with mock.patch.object(workflow.staging, "stage", side_effect=self.fake_stage):
            workflow.run(**self.args)
        manifest = self.root / "mapping.json"
        manifest.write_text(json.dumps({"schema": 1, "snapshot": "d" * 64, "staging": str(self.target), "credentialPolicy": "excluded",
                                        "mappings": [{"source": "file", "destination": str(self.root / "restored"),
                                                      "uid": os.getuid(), "gid": os.getgid()}]}))
        preview = plan.make_plan(str(manifest), str(self.state_dir))
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(plan.main([str(manifest), "--state-dir", str(self.state_dir),
                                        "--approve-review", "0" * 64]), 2)
            self.assertEqual(plan.main([str(manifest), "--state-dir", str(self.state_dir),
                                        "--approve-review", preview["reviewSha256"]]), 0)
        with state.locked_directory(self.state_dir) as fd:
            self.assertEqual(state.read(fd)["tasks"]["restore-review"]["status"], "complete")
        self.assertFalse((self.root / "restored").exists())

    def test_credential_restore_needs_separate_enrollment_confirmation(self):
        with mock.patch.object(workflow.staging, "stage", side_effect=self.fake_stage):
            workflow.run(**self.args)
        manifest = self.root / "mapping.json"
        data = {"schema": 1, "snapshot": "d" * 64, "staging": str(self.target),
                "mappings": [{"source": "file", "destination": str(self.root / "restored"),
                              "uid": os.getuid(), "gid": os.getgid()}]}
        manifest.write_text(json.dumps(data))
        unspecified = plan.make_plan(str(manifest), str(self.state_dir))["reviewSha256"]
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(plan.main([str(manifest), "--state-dir", str(self.state_dir),
                                        "--approve-review", unspecified]), 2)
        data["credentialPolicy"] = "enrolled"
        manifest.write_text(json.dumps(data))
        review = plan.make_plan(str(manifest), str(self.state_dir))["reviewSha256"]
        args = [str(manifest), "--state-dir", str(self.state_dir), "--approve-review", review]
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(plan.main(args), 2)
            self.assertEqual(plan.main(args + ["--confirm-credentials", review]), 0)
            apply_args = [str(manifest), "--state-dir", str(self.state_dir), "--apply-review", review] + self.apply_options
            self.assertEqual(apply_restore.main(apply_args), 1)
            self.assertEqual(apply_restore.main(apply_args + ["--confirm-credentials", review]), 0)

    def test_approved_restore_is_idempotent_and_never_overwrites_conflicts(self):
        with mock.patch.object(workflow.staging, "stage", side_effect=self.fake_stage):
            workflow.run(**self.args)
        manifest = self.root / "mapping.json"
        target = self.root / "restored"
        manifest.write_text(json.dumps({"schema": 1, "snapshot": "d" * 64, "staging": str(self.target), "credentialPolicy": "excluded",
                                        "mappings": [{"source": "file", "destination": str(target),
                                                      "uid": os.getuid(), "gid": os.getgid()}]}))
        review = plan.make_plan(str(manifest), str(self.state_dir))["reviewSha256"]
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(apply_restore.main([str(manifest), "--state-dir", str(self.state_dir),
                                                 "--apply-review", review] + self.apply_options), 1)
            self.assertEqual(plan.main([str(manifest), "--state-dir", str(self.state_dir), "--approve-review", review]), 0)
            with mock.patch.object(apply_restore, "live_prerequisites", side_effect=state.StateError("unavailable")):
                self.assertEqual(apply_restore.main([str(manifest), "--state-dir", str(self.state_dir),
                                                     "--apply-review", review] + self.apply_options), 1)
            self.assertFalse(target.exists())
            self.assertEqual(state.status(str(self.state_dir))["tasks"]["restore-review"]["status"], "complete")
            self.assertEqual(apply_restore.main([str(manifest), "--state-dir", str(self.state_dir),
                                                 "--apply-review", review] + self.apply_options), 0)
            self.assertEqual(apply_restore.main([str(manifest), "--state-dir", str(self.state_dir),
                                                 "--apply-review", review] + self.apply_options), 0)
            target.write_text("user change")
            self.assertEqual(apply_restore.main([str(manifest), "--state-dir", str(self.state_dir),
                                                 "--apply-review", review] + self.apply_options), 1)
        self.assertEqual(target.read_text(), "user change")

    def test_partial_restore_retries_remaining_mapping_without_overwrite(self):
        def stage_two(**kwargs):
            self.target.mkdir()
            (self.target / "one").write_text("one")
            (self.target / "two").write_text("two")
            return {"schema": 1, "snapshot": kwargs["snapshot"], "staging": kwargs["destination"],
                    "verification": "restic-restore-verify", "approved": False,
                    "stagingSha256": restore._inspect_tree(self.target, allow_symlinks=True)}
        with mock.patch.object(workflow.staging, "stage", side_effect=stage_two):
            workflow.run(**self.args)
        manifest = self.root / "mapping.json"
        one, two = self.root / "one", self.root / "two"
        manifest.write_text(json.dumps({"schema": 1, "snapshot": "d" * 64, "staging": str(self.target), "credentialPolicy": "excluded",
                                        "mappings": [{"source": name, "destination": str(self.root / name),
                                                      "uid": os.getuid(), "gid": os.getgid()}
                                                     for name in ("one", "two")]}))
        review = plan.make_plan(str(manifest), str(self.state_dir))["reviewSha256"]
        original = restore_copy.copy_mapping
        calls = []
        def interrupt(staging, mapping):
            calls.append(mapping["source"])
            if mapping["source"] == "two":
                raise OSError("synthetic interruption")
            return original(staging, mapping)
        args = [str(manifest), "--state-dir", str(self.state_dir), "--apply-review", review] + self.apply_options
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(plan.main([str(manifest), "--state-dir", str(self.state_dir), "--approve-review", review]), 0)
            with mock.patch.object(restore_copy, "copy_mapping", side_effect=interrupt):
                self.assertEqual(apply_restore.main(args), 1)
            self.assertEqual(one.read_text(), "one")
            self.assertFalse(two.exists())
            with mock.patch.object(restore_copy, "copy_mapping", wraps=original) as retry:
                self.assertEqual(apply_restore.main(args), 0)
            self.assertEqual([call.args[1]["source"] for call in retry.call_args_list], ["two"])
        self.assertEqual(one.read_text(), "one")
        self.assertEqual(two.read_text(), "two")

    def test_live_prerequisite_loss_stops_before_next_mapping(self):
        def stage_two(**kwargs):
            self.target.mkdir()
            (self.target / "one").write_text("one")
            (self.target / "two").write_text("two")
            return {"schema": 1, "snapshot": kwargs["snapshot"], "staging": kwargs["destination"],
                    "verification": "restic-restore-verify", "approved": False,
                    "stagingSha256": restore._inspect_tree(self.target, allow_symlinks=True)}
        with mock.patch.object(workflow.staging, "stage", side_effect=stage_two):
            workflow.run(**self.args)
        manifest = self.root / "mapping.json"
        manifest.write_text(json.dumps({"schema": 1, "snapshot": "d" * 64, "staging": str(self.target), "credentialPolicy": "excluded",
                                        "mappings": [{"source": name, "destination": str(self.root / name),
                                                      "uid": os.getuid(), "gid": os.getgid()}
                                                     for name in ("one", "two")]}))
        review = plan.make_plan(str(manifest), str(self.state_dir))["reviewSha256"]
        args = [str(manifest), "--state-dir", str(self.state_dir), "--apply-review", review] + self.apply_options
        original = restore_copy.copy_mapping
        live = [True]
        def check(_args):
            if not live[0]:
                raise state.StateError("fixture prerequisite unavailable")
            return True
        def copy_then_fail(staging, mapping):
            original(staging, mapping)
            live[0] = False
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(plan.main([str(manifest), "--state-dir", str(self.state_dir), "--approve-review", review]), 0)
            with mock.patch.object(apply_restore, "live_prerequisites", side_effect=check), \
                 mock.patch.object(restore_copy, "copy_mapping", side_effect=copy_then_fail):
                self.assertEqual(apply_restore.main(args), 1)
        self.assertEqual((self.root / "one").read_text(), "one")
        self.assertFalse((self.root / "two").exists())
        self.assertNotEqual(state.status(str(self.state_dir))["tasks"]["restore-apply"]["status"], "complete")


if __name__ == "__main__":
    unittest.main()
