#!/usr/bin/env python3
"""Reconciliation scope and plan fixtures never invoke real applications."""
from pathlib import Path
import contextlib
import io
import json
import subprocess
import sys
from types import SimpleNamespace
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_reconcile as reconcile


class ReconciliationVerification(unittest.TestCase):
    def test_user_worker_is_started_with_explicit_unprivileged_account(self):
        account = SimpleNamespace(pw_name="fixture", pw_uid=1000, pw_gid=1000, pw_dir="/home/fixture")
        request = dict(system="/nix/store/" + "b" * 32 + "-nixos-system-fixture", task="user-apps",
                       executable="/nix/store/" + "a" * 32 + "-fixture/bin/flatpak-reconcile",
                       manifest="/nix/store/" + "c" * 32 + "-manifest", owner_uid=1000,
                       approval="d" * 64, apply_requested=False)
        with mock.patch.object(reconcile.os, "geteuid", return_value=0), \
             mock.patch.object(reconcile.pwd, "getpwuid", return_value=account), \
             mock.patch.object(reconcile.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run:
            self.assertTrue(reconcile.run_user_scope(**request))
            self.assertEqual(run.call_args.kwargs["env"]["HOME"], "/home/fixture")
            self.assertTrue(callable(run.call_args.kwargs["preexec_fn"]))
            self.assertTrue(run.call_args.kwargs["close_fds"])
            self.assertEqual(json.loads(run.call_args.kwargs["input"])["owner_uid"], 1000)

    def test_system_cli_defaults_to_plan_without_running_reconciler(self):
        values = {"state-dir": "/fixture/state", "system": "/fixture/system", "executable": "/fixture/exe",
                  "manifest": "/fixture/manifest", "bundle": "/fixture/bundle", "manifest-digest": "a" * 64,
                  "trust-anchor": "/fixture/key", "trust-anchor-digest": "b" * 64, "identity": "fixture",
                  "revision": "c" * 40, "tag": "fixture", "profile": "laptop", "inventory": "/fixture/inventory",
                  "inventory-sha256": "d" * 64, "owner-uid": "1000"}
        argv = [part for key, value in values.items() for part in ("--" + key, value)]
        output = io.StringIO()
        with contextlib.redirect_stdout(output), mock.patch.object(reconcile, "run_journaled") as run:
            self.assertEqual(reconcile.main(argv), 0)
            run.assert_not_called()
        report = json.loads(output.getvalue())
        self.assertEqual(report["deploymentVerification"], "not-run")
        self.assertEqual(report["reconciliationVerification"], "not-run")
        self.assertEqual(report["system"], values["system"])
        self.assertEqual(report["manifest"], values["manifest"])
        self.assertEqual(report["executable"], values["executable"])
        self.assertEqual(report["ownerUid"], 1000)

    def test_reconciliation_environment_excludes_shell_and_loader_overrides(self):
        with mock.patch.dict(reconcile.os.environ, {"LD_PRELOAD": "/fixture/evil", "BASH_ENV": "/fixture/evil",
                                                     "FLATPAK_BIN": "/fixture/evil", "PATH": "/fixture/bin",
                                                     "HOME": "/fixture/home"}, clear=True):
            user = reconcile._environment("user-apps")
            system = reconcile._environment("system-apps")
            self.assertEqual(user["HOME"], "/fixture/home")
            self.assertEqual(system["PATH"], "/run/current-system/sw/bin")
            self.assertTrue({"LD_PRELOAD", "BASH_ENV", "FLATPAK_BIN"}.isdisjoint(user))

    def test_journal_requires_verified_deployment_and_exact_approval(self):
        root = "/nix/store/" + "a" * 32 + "-fixture"
        args = dict(system="/nix/store/" + "b" * 32 + "-nixos-system-fixture",
                    task="user-apps", executable=root + "/bin/flatpak-reconcile",
                    manifest=root + "/manifest.json", owner_uid=1000)
        approval = reconcile.input_digest(**args)
        deployment = mock.Mock(return_value=True)
        with mock.patch.object(reconcile.step, "run_step", return_value="complete") as run:
            with self.assertRaises(reconcile.state.StateError):
                reconcile.run_journaled(**args, state_dir="/fixture/state", approval="0" * 64,
                                        deployment_digest="c" * 64, verify_deployment=deployment)
            run.assert_not_called()
            self.assertEqual(reconcile.run_journaled(**args, state_dir="/fixture/state", approval=approval,
                                                      deployment_digest="c" * 64, verify_deployment=deployment),
                             "complete")
            self.assertEqual(run.call_args.kwargs["prerequisites"]["deployment"], ("c" * 64, deployment))

    def test_apply_requires_approval_and_fresh_postcondition(self):
        root = "/nix/store/" + "a" * 32 + "-fixture"
        args = dict(system="/nix/store/" + "b" * 32 + "-nixos-system-fixture",
                    task="user-apps", executable=root + "/bin/flatpak-reconcile",
                    manifest=root + "/manifest.json", owner_uid=1000)
        approval = reconcile.input_digest(**args)
        with mock.patch.object(reconcile.os, "geteuid", return_value=1000), \
             mock.patch.object(reconcile, "inputs_in_closure", return_value=True), \
             mock.patch.object(reconcile, "verify", side_effect=[False, True]), \
             mock.patch.object(reconcile.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run:
            with self.assertRaises(reconcile.state.StateError):
                reconcile.apply(**args, approval="0" * 64, verify_deployment=lambda: True)
            run.assert_not_called()
            self.assertEqual(reconcile.apply(**args, approval=approval, verify_deployment=lambda: True), "complete")
            self.assertIn("--user", run.call_args.args[0])
            self.assertIn("--apply", run.call_args.args[0])

    def test_inputs_must_belong_to_the_approved_system_closure(self):
        system = "/nix/store/" + "a" * 32 + "-nixos-system-fixture"
        executable = "/nix/store/" + "b" * 32 + "-reconciler/bin/flatpak-reconcile"
        manifest = "/nix/store/" + "c" * 32 + "-manifest.json"
        closure = (system + "\n" + executable.rsplit("/bin/", 1)[0] + "\n" + manifest + "\n").encode()
        with mock.patch.object(reconcile.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, closure)) as run:
            self.assertTrue(reconcile.inputs_in_closure(system, executable, manifest))
            with mock.patch.object(reconcile.os.path, "realpath", return_value="/tmp/mutable"):
                self.assertFalse(reconcile.inputs_in_closure(system, executable, manifest))
            run.return_value = subprocess.CompletedProcess([], 0, system.encode() + b"\n")
            self.assertFalse(reconcile.inputs_in_closure(system, executable, manifest))
            with self.assertRaises(reconcile.state.StateError):
                reconcile.inputs_in_closure(system, executable, manifest + "/../other")

    def test_correct_scope_and_fresh_clean_plan_are_required(self):
        root = "/nix/store/" + "a" * 32 + "-fixture"
        args = dict(task="user-apps", executable=root + "/bin/flatpak-reconcile",
                    manifest=root + "/manifest.json", owner_uid=1000)
        clean = b"scope: user\nmode: plan\nsummary: missing=0 mismatches=0 remote_missing=0\n"
        with mock.patch.object(reconcile.os, "geteuid", return_value=1000), \
             mock.patch.object(reconcile.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, clean)) as run:
            self.assertTrue(reconcile.verify(**args))
            self.assertIn("--user", run.call_args.args[0])
            self.assertNotIn("--apply", run.call_args.args[0])
            run.return_value = subprocess.CompletedProcess([], 0, clean.replace(b"missing=0", b"missing=1", 1))
            self.assertFalse(reconcile.verify(**args))
            run.return_value = subprocess.CompletedProcess([], 1, clean)
            self.assertFalse(reconcile.verify(**args))
        with mock.patch.object(reconcile.os, "geteuid", return_value=0), \
             mock.patch.object(reconcile.subprocess, "run") as run:
            with self.assertRaises(reconcile.state.StateError):
                reconcile.verify(**args)
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
