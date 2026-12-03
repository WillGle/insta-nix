#!/usr/bin/env python3
"""D04 controller tests use temporary journals and mocked read-only checks."""
import argparse
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "install"))
import orchestrate


def arguments(directory):
    return argparse.Namespace(bundle="/fixture/release", journal_dir=directory,
                              expected_inventory="/fixture/identity", trust_anchor="/fixture/anchor",
                              trust_anchor_sha256="d" * 64, signer_identity="fixture",
                              release_sha="a" * 40, stable_tag="stable-fixture",
                              manifest_sha256="b" * 64, inventory_sha256="c" * 64,
                              disk_by_id="/dev/disk/by-id/fixture", disk_serial="fixture",
                              backup_approval="fixture-backup-approved", ssh_host="fixture-host",
                              ssh_user="operator", ssh_port=2222, known_hosts="/fixture/known_hosts",
                              known_hosts_sha256="d" * 64, remote_bundle="/var/lib/release",
                              reconnect_timeout=300, confirm_rebooted=None)


class Controller(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="d04-controller-")
        os.chmod(self.temp.name, 0o700)
        self.args = arguments(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def read(self):
        return json.loads((Path(self.temp.name) / "journal.json").read_text())

    def test_cli_plan_and_dry_run_do_not_create_files_and_invalid_option_fails(self):
        script = str(root / "install" / "orchestrate.sh")
        for option in ("--plan", "--dry-run"):
            result = subprocess.run(["bash", script, option], cwd=self.temp.name,
                                    capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("no action taken", result.stdout)
            self.assertEqual(list(Path(self.temp.name).iterdir()), [])
        result = subprocess.run(["bash", script, "--unknown"], cwd=self.temp.name,
                                capture_output=True, text=True, check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(list(Path(self.temp.name).iterdir()), [])

    def test_explicit_phase_dispatch_does_not_run_other_phases(self):
        result = {"operationId": "fixture", "phase": "prepare", "result": "complete"}
        phase_functions = {"prepare": "prepare_with_fresh_approval", "mount": "mount_prepared",
                           "install": "install_with_verified_mounts", "resume": "resume_safe"}
        for action, function in phase_functions.items():
            with self.subTest(action=action), \
                 mock.patch.object(orchestrate, "parser") as parser, \
                 mock.patch.object(orchestrate, function, return_value=result) as selected:
                self.args.action = action
                parser.return_value.parse_args.return_value = self.args
                self.assertEqual(orchestrate.main([]), 1)
                selected.assert_called_once_with(self.args)

    def test_resume_reports_actual_phase_without_claiming_install_unavailable(self):
        current = {"operationId": "fixture", "phase": "install", "result": "complete"}
        output, errors = io.StringIO(), io.StringIO()
        self.args.action = "resume"
        with mock.patch.object(orchestrate, "parser") as parser, \
             mock.patch.object(orchestrate, "resume_safe", return_value=current), \
             contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            parser.return_value.parse_args.return_value = self.args
            self.assertEqual(orchestrate.main([]), 1)
        self.assertEqual(json.loads(output.getvalue())["installation"], "incomplete")
        self.assertNotIn("automatic installation remains unavailable", errors.getvalue())

    def test_bound_plan_displays_identity_without_inspection_or_writes(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output), \
             mock.patch.object(orchestrate, "verify_inputs") as verify, \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            self.assertEqual(orchestrate.plan(self.args), 0)
        value = json.loads(output.getvalue())
        self.assertEqual(value["binding"]["diskById"], self.args.disk_by_id)
        self.assertEqual(value["binding"]["diskSerial"], self.args.disk_serial)
        self.assertEqual(value["binding"]["manifestSha256"], self.args.manifest_sha256)
        self.assertEqual(value["verification"], "not-run")
        self.assertEqual(value["authorization"], "not-granted")
        self.assertIsNone(value["operationId"])
        verify.assert_not_called()
        run.assert_not_called()
        self.assertEqual(list(Path(self.temp.name).iterdir()), [])

    def test_bound_plan_rejects_relative_and_parent_paths(self):
        for path in ("relative/path", "/tmp/../elsewhere", "/tmp/line\nbreak"):
            with self.subTest(path=path):
                self.args.bundle = path
                with self.assertRaises(orchestrate.journal.JournalError):
                    orchestrate.plan(self.args)

    def write_failed_phase(self, phase):
        current = orchestrate.journal.new_state(orchestrate.make_binding(self.args))
        with orchestrate.journal.locked_directory(self.temp.name) as fd:
            orchestrate.journal.write_state(fd, current)
            for next_phase in orchestrate.journal.PHASES:
                if next_phase != current["phase"]:
                    approval = None
                    if next_phase == "prepare":
                        approval = {"operationId": current["operationId"],
                                    "diskSerial": current["binding"]["diskSerial"],
                                    "manifestSha256": current["binding"]["manifestSha256"]}
                    current = orchestrate.step(fd, current, next_phase, "started", approval=approval)
                result = "failed" if next_phase == phase else "complete"
                current = orchestrate.step(fd, current, next_phase, result)
                if next_phase == phase:
                    break
        return current

    def test_reconcile_requires_complete_fresh_mount_and_install_evidence(self):
        for phase, checker in (("mount", "verify_mounts"), ("install", "verify_installed")):
            with self.subTest(phase=phase):
                path = Path(self.temp.name) / "journal.json"
                if path.exists():
                    path.unlink()
                self.write_failed_phase(phase)
                with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
                     mock.patch.object(orchestrate.checks, checker,
                                       side_effect=orchestrate.checks.CheckError("not verified")):
                    with self.assertRaises(orchestrate.checks.CheckError):
                        orchestrate.reconcile_later_phase(self.args)
                self.assertEqual(self.read()["result"], "failed")
                with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
                     mock.patch.object(orchestrate.checks, checker):
                    self.assertEqual(orchestrate.reconcile_later_phase(self.args)["result"], "complete")

    def test_resume_safe_reconciles_prepare_without_any_installer_invocation(self):
        self.write_failed_phase("prepare")
        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.checks, "verify_prepared") as inspect, \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            recovered = orchestrate.resume_safe(self.args)
        self.assertEqual((recovered["phase"], recovered["result"]), ("prepare", "complete"))
        inspect.assert_called_once()
        run.assert_not_called()

    def test_resume_safe_rejects_changed_trust_binding(self):
        self.write_failed_phase("prepare")
        self.args.trust_anchor_sha256 = "e" * 64
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.checks, "verify_prepared") as inspect:
            with self.assertRaises(orchestrate.journal.JournalError):
                orchestrate.resume_safe(self.args)
        inspect.assert_not_called()

    def test_resume_never_grants_authorization_or_advances_reboot_phases(self):
        for phase in ("authorization", "reconnect", "verify", "handoff"):
            with self.subTest(phase=phase):
                path = Path(self.temp.name) / "journal.json"
                if path.exists():
                    path.unlink()
                before = self.write_failed_phase(phase)
                with mock.patch.object(orchestrate, "verify_inputs"), \
                     mock.patch.object(orchestrate.subprocess, "run") as run, \
                     mock.patch.object(orchestrate.remote, "reconnect_and_verify") as ssh:
                    with self.assertRaises(orchestrate.journal.JournalError):
                        orchestrate.resume_safe(self.args)
                self.assertEqual(self.read(), before)
                run.assert_not_called()
                ssh.assert_not_called()

    def test_resume_rechecks_completed_destructive_and_install_phases_without_replay(self):
        for phase, checker in (("prepare", "verify_prepared"), ("mount", "verify_mounts"),
                               ("install", "verify_installed")):
            with self.subTest(phase=phase):
                path = Path(self.temp.name) / "journal.json"
                if path.exists():
                    path.unlink()
                failed = self.write_failed_phase(phase)
                with orchestrate.journal.locked_directory(self.temp.name) as fd:
                    current = orchestrate.step(fd, failed, phase, "complete", resume=True, inspected=True)
                with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
                     mock.patch.object(orchestrate.checks, checker) as inspect, \
                     mock.patch.object(orchestrate.subprocess, "run") as run:
                    result = orchestrate.resume_safe(self.args)
                self.assertEqual(result, current)
                inspect.assert_called_once()
                run.assert_not_called()

    def test_resume_install_retries_only_after_mount_checks_and_never_prepares(self):
        self.write_failed_phase("install")
        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.checks, "verify_mounts") as mounts, \
             mock.patch.object(orchestrate.checks, "verify_installed",
                               side_effect=[orchestrate.checks.CheckError("incomplete"), None]), \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            result = orchestrate.resume_safe(self.args)
        self.assertEqual((result["phase"], result["result"]), ("install", "complete"))
        self.assertGreaterEqual(mounts.call_count, 2)
        run.assert_called_once()
        self.assertIn("--install-mounted", run.call_args.args[0])
        self.assertNotIn("--prepare-disk", run.call_args.args[0])

    def test_resume_install_does_not_retry_if_already_verified(self):
        self.write_failed_phase("install")
        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.checks, "verify_mounts"), \
             mock.patch.object(orchestrate.checks, "verify_installed"), \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            result = orchestrate.resume_safe(self.args)
        self.assertEqual(result["result"], "complete")
        run.assert_not_called()

    def test_resume_install_rejects_unsafe_mount_before_retry(self):
        self.write_failed_phase("install")
        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.checks, "verify_mounts",
                               side_effect=orchestrate.checks.CheckError("unexpected mount")), \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            with self.assertRaises(orchestrate.checks.CheckError):
                orchestrate.resume_safe(self.args)
        self.assertEqual(self.read()["result"], "failed")
        run.assert_not_called()

    def test_full_disk_during_install_retry_stays_failed_without_format(self):
        self.write_failed_phase("install")
        failure = subprocess.CalledProcessError(1, ["install-mounted"], stderr=b"No space left on device")
        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.checks, "verify_mounts"), \
             mock.patch.object(orchestrate.checks, "verify_installed",
                               side_effect=orchestrate.checks.CheckError("incomplete install")), \
             mock.patch.object(orchestrate.subprocess, "run", side_effect=failure) as run:
            with self.assertRaises(subprocess.CalledProcessError):
                orchestrate.resume_safe(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("install", "failed"))
        self.assertEqual(run.call_count, 1)
        self.assertIn("--install-mounted", run.call_args.args[0])
        self.assertNotIn("--prepare-disk", run.call_args.args[0])

    def test_boot_verification_requires_operation_confirmation_and_can_retry(self):
        current = self.write_failed_phase("reconnect")
        self.args.confirm_rebooted = "wrong-operation"
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.remote, "reconnect_and_verify") as ssh:
            with self.assertRaises(orchestrate.journal.JournalError):
                orchestrate.verify_boot_after_reboot(self.args)
            ssh.assert_not_called()
        self.args.confirm_rebooted = current["operationId"]
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.checks, "verify_booted_identity"), \
             mock.patch.object(orchestrate.remote, "reconnect_and_verify",
                               side_effect=orchestrate.remote.RemoteError("wrong host")):
            with self.assertRaises(orchestrate.remote.RemoteError):
                orchestrate.verify_boot_after_reboot(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("reconnect", "failed"))
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.checks, "verify_booted_identity") as disk_check, \
             mock.patch.object(orchestrate.remote, "reconnect_and_verify") as ssh:
            result = orchestrate.verify_boot_after_reboot(self.args)
        self.assertEqual((result["phase"], result["result"]), ("handoff", "complete"))
        self.assertEqual(ssh.call_count, 1)
        self.assertEqual(disk_check.call_count, 2)

    def test_boot_verification_rejects_wrong_disk_before_ssh(self):
        current = self.write_failed_phase("reconnect")
        self.args.confirm_rebooted = current["operationId"]
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.checks, "verify_booted_identity",
                               side_effect=orchestrate.checks.CheckError("wrong disk")), \
             mock.patch.object(orchestrate.remote, "reconnect_and_verify") as ssh:
            with self.assertRaises(orchestrate.checks.CheckError):
                orchestrate.verify_boot_after_reboot(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("reconnect", "failed"))
        ssh.assert_not_called()

    def test_boot_identity_change_after_ssh_prevents_handoff(self):
        current = self.write_failed_phase("reconnect")
        self.args.confirm_rebooted = current["operationId"]
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.checks, "verify_booted_identity",
                               side_effect=[None, orchestrate.checks.CheckError("disk changed")]), \
             mock.patch.object(orchestrate.remote, "reconnect_and_verify") as ssh:
            with self.assertRaises(orchestrate.checks.CheckError):
                orchestrate.verify_boot_after_reboot(self.args)
        ssh.assert_called_once()
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("reconnect", "failed"))

    def test_preflight_only_never_invokes_mutating_installer_modes(self):
        with mock.patch.object(orchestrate, "verify_inputs") as verify, \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            self.assertEqual(orchestrate.preflight(self.args), 1)
        current = self.read()
        self.assertEqual((current["phase"], current["result"]), ("preflight", "complete"))
        self.assertEqual(verify.call_count, 3)
        run.assert_called_once()
        argv = run.call_args.args[0]
        self.assertIn("--preflight", argv)
        self.assertNotIn("--prepare-disk", argv)
        self.assertNotIn("--install-mounted", argv)
        self.assertEqual(run.call_args.kwargs["stdin"], subprocess.DEVNULL)

    def test_release_failure_leaves_no_journal_or_lock(self):
        with mock.patch.object(orchestrate, "verify_inputs", side_effect=orchestrate.checks.CheckError("bad signature")):
            with self.assertRaises(orchestrate.checks.CheckError):
                orchestrate.preflight(self.args)
        self.assertEqual(list(Path(self.temp.name).iterdir()), [])

    def test_preflight_failure_records_failure_without_preparing(self):
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "fixture")) as run:
            with self.assertRaises(subprocess.CalledProcessError):
                orchestrate.preflight(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("preflight", "failed"))
        self.assertIn("--preflight", run.call_args.args[0])
        self.assertNotIn("--prepare-disk", run.call_args.args[0])

    def test_resume_failed_preflight_rechecks_without_formatting(self):
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "fixture")):
            with self.assertRaises(subprocess.CalledProcessError):
                orchestrate.preflight(self.args)
        with mock.patch.object(orchestrate, "verify_inputs") as verify, \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            recovered = orchestrate.resume_readonly(self.args)
        self.assertEqual((recovered["phase"], recovered["result"]), ("preflight", "complete"))
        self.assertGreaterEqual(verify.call_count, 2)
        run.assert_called_once()
        self.assertIn("--preflight", run.call_args.args[0])
        self.assertNotIn("--prepare-disk", run.call_args.args[0])

    def test_resume_revalidates_completed_preflight_and_records_failure(self):
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.subprocess, "run"):
            orchestrate.preflight(self.args)
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "fixture")):
            with self.assertRaises(subprocess.CalledProcessError):
                orchestrate.resume_readonly(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("preflight", "failed"))

    def test_second_apply_does_not_replace_operation(self):
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.subprocess, "run") as run:
            orchestrate.preflight(self.args)
            previous = self.read()
            with self.assertRaises(orchestrate.journal.JournalError):
                orchestrate.preflight(self.args)
        self.assertEqual(self.read(), previous)
        run.assert_called_once()

    def test_prepare_requires_terminal_and_exact_operation_approval(self):
        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.subprocess, "run"):
            orchestrate.preflight(self.args)
            with mock.patch.object(orchestrate.sys.stdin, "isatty", return_value=False):
                with self.assertRaises(orchestrate.journal.JournalError):
                    orchestrate.prepare_with_fresh_approval(self.args)
            with mock.patch.object(orchestrate.sys.stdin, "isatty", return_value=True), \
                 mock.patch("builtins.input", return_value="wrong approval"):
                with self.assertRaises(orchestrate.journal.JournalError):
                    orchestrate.prepare_with_fresh_approval(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("authorization", "failed"))

    def test_interrupted_authorization_requires_explicit_fresh_approval(self):
        def approved(prompt):
            return prompt.removeprefix("Type ").removesuffix(" to approve this disk preparation: ")

        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.subprocess, "run") as run, \
             mock.patch.object(orchestrate.checks, "verify_prepared"), \
             mock.patch.object(orchestrate.sys.stdin, "isatty", return_value=True):
            orchestrate.preflight(self.args)
            with mock.patch("builtins.input", return_value="wrong"):
                with self.assertRaises(orchestrate.journal.JournalError):
                    orchestrate.prepare_with_fresh_approval(self.args)
            with self.assertRaises(orchestrate.journal.JournalError):
                orchestrate.resume_safe(self.args)
            with mock.patch("builtins.input", side_effect=approved) as confirm:
                result = orchestrate.prepare_with_fresh_approval(self.args)
        self.assertEqual((result["phase"], result["result"]), ("prepare", "complete"))
        confirm.assert_called_once()
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(sum("--preflight" in command for command in commands), 3)
        self.assertEqual(sum("--prepare-disk" in command for command in commands), 1)

    def test_failed_prepare_never_retries_on_existing_operation(self):
        def approved(prompt):
            return prompt.removeprefix("Type ").removesuffix(" to approve this disk preparation: ")

        def run(argv, **kwargs):
            if "--prepare-disk" in argv:
                raise subprocess.CalledProcessError(1, argv)

        with mock.patch.object(orchestrate, "verify_inputs"), \
             mock.patch.object(orchestrate.subprocess, "run", side_effect=run) as invoked:
            orchestrate.preflight(self.args)
            with mock.patch.object(orchestrate.sys.stdin, "isatty", return_value=True), \
                 mock.patch("builtins.input", side_effect=approved):
                with self.assertRaises(subprocess.CalledProcessError):
                    orchestrate.prepare_with_fresh_approval(self.args)
                with self.assertRaises(orchestrate.journal.JournalError):
                    orchestrate.prepare_with_fresh_approval(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("prepare", "failed"))
        prepare_calls = [call for call in invoked.call_args_list if "--prepare-disk" in call.args[0]]
        self.assertEqual(len(prepare_calls), 1)

    def test_interrupted_prepare_can_be_reconciled_only_after_inspection(self):
        def approved(prompt):
            return prompt.removeprefix("Type ").removesuffix(" to approve this disk preparation: ")

        def run(argv, **kwargs):
            if "--prepare-disk" in argv:
                raise subprocess.CalledProcessError(1, argv)

        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.subprocess, "run", side_effect=run) as invoked, \
             mock.patch.object(orchestrate.sys.stdin, "isatty", return_value=True), \
             mock.patch("builtins.input", side_effect=approved):
            orchestrate.preflight(self.args)
            with self.assertRaises(subprocess.CalledProcessError):
                orchestrate.prepare_with_fresh_approval(self.args)
            with mock.patch.object(orchestrate.checks, "verify_prepared", side_effect=orchestrate.checks.CheckError("partial")):
                with self.assertRaises(orchestrate.checks.CheckError):
                    orchestrate.reconcile_preparation(self.args)
            self.assertEqual(self.read()["result"], "failed")
            with mock.patch.object(orchestrate.checks, "verify_prepared"):
                self.assertEqual(orchestrate.reconcile_preparation(self.args)["result"], "complete")
        prepare_calls = [call for call in invoked.call_args_list if "--prepare-disk" in call.args[0]]
        self.assertEqual(len(prepare_calls), 1)

    def test_unexpected_mount_prevents_install_and_cannot_trigger_format(self):
        def approved(prompt):
            return prompt.removeprefix("Type ").removesuffix(" to approve this disk preparation: ")

        with mock.patch.object(orchestrate, "verify_inputs", return_value={}), \
             mock.patch.object(orchestrate.subprocess, "run") as run, \
             mock.patch.object(orchestrate.checks, "verify_prepared"), \
             mock.patch.object(orchestrate.sys.stdin, "isatty", return_value=True), \
             mock.patch("builtins.input", side_effect=approved):
            orchestrate.preflight(self.args)
            orchestrate.prepare_with_fresh_approval(self.args)
            with mock.patch.object(orchestrate.checks, "inspect_mount_progress",
                                   side_effect=orchestrate.checks.CheckError("extra mount")):
                with self.assertRaises(orchestrate.checks.CheckError):
                    orchestrate.mount_prepared(self.args)
        self.assertEqual((self.read()["phase"], self.read()["result"]), ("prepare", "complete"))
        calls = [call.args[0] for call in run.call_args_list]
        self.assertEqual(sum("--prepare-disk" in argv for argv in calls), 1)
        self.assertFalse(any("--install-mounted" in argv for argv in calls))


if __name__ == "__main__":
    unittest.main()
