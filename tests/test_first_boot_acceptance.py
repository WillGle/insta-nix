#!/usr/bin/env python3
"""Acceptance fixtures use synthetic state and no machine operations."""
import os
import contextlib
import io
import json
from pathlib import Path
import shutil
import sqlite3
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "install"))
import first_boot_acceptance as acceptance
import first_boot_acceptance_cli as cli
import first_boot_restore_copy as restore_copy
import first_boot_restore_plan as restore_plan
import first_boot_state as state


class Acceptance(unittest.TestCase):
    def test_contract_plan_is_read_only_and_requires_explicit_owner_actions(self):
        with tempfile.TemporaryDirectory(prefix="d05-acceptance-contract-") as directory:
            path = Path(directory) / "contract.json"
            release = dict.fromkeys(("bundle", "manifest_digest", "trust_anchor", "trust_anchor_digest", "identity",
                                     "revision", "tag", "profile", "expected_inventory_digest", "expected_system"), "fixture")
            base = dict.fromkeys(("expected_system", "transition_config", "transition_sha256", "secret_manifest",
                                  "secret_checker", "inventory", "inventory_sha256", "disk_by_id", "disk_serial"), "fixture")
            apps = {name: {"executable": "fixture", "manifest": "fixture", "owner_uid": 1000}
                    for name in ("system-apps", "user-apps", "tools")}
            contract = {"schema": 1, "release": release, "base": base, "reconcile": apps,
                        "restoreManifest": "/fixture/restore.json", "restoreReview": "a" * 64,
                        "ownerActions": {key: "not-applicable" for key in ("login", "oauth", "mfa", "applicationVerification")}}
            path.write_text(json.dumps(contract))
            output = io.StringIO()
            missing = Path(directory) / "missing-state"
            with contextlib.redirect_stdout(output):
                self.assertEqual(cli.main(["--state-dir", str(missing), "--contract", str(path)]), 0)
            self.assertEqual(json.loads(output.getvalue())["liveVerification"], "not-run")
            self.assertFalse(missing.exists())
            contract["ownerActions"]["mfa"] = "pending"
            path.write_text(json.dumps(contract))
            self.assertEqual(cli.read_contract(str(path))[0]["ownerActions"]["mfa"], "pending")
    def test_completion_requires_all_live_conditions_and_rechecks_on_retry(self):
        with tempfile.TemporaryDirectory(prefix="d05-acceptance-") as directory:
            os.chmod(directory, 0o700)
            checks = {name: ("a" * 64, lambda: True) for name in state.DEPENDENCIES["acceptance"]}
            with state.locked_directory(directory) as fd:
                current = state.read(fd)
                for name, (digest, _) in checks.items():
                    current = state.update(fd, current, name, digest, "started")
                    current = state.update(fd, current, name, digest, "complete")
            ready = [False]
            with self.assertRaises(state.StateError):
                acceptance.run(state_dir=directory, prerequisites=checks, acceptance_digest="b" * 64,
                               verify_acceptance=lambda: ready[0])
            self.assertEqual(state.status(directory)["tasks"]["acceptance"]["status"], "failed")
            ready[0] = True
            self.assertEqual(acceptance.run(state_dir=directory, prerequisites=checks, acceptance_digest="b" * 64,
                                            verify_acceptance=lambda: ready[0]), "complete")
            ready[0] = False
            with self.assertRaises(state.StateError):
                acceptance.run(state_dir=directory, prerequisites=checks, acceptance_digest="b" * 64,
                               verify_acceptance=lambda: ready[0])
            self.assertEqual(state.status(directory)["tasks"]["acceptance"]["status"], "failed")
    def test_restore_acceptance_requires_verified_database_and_files_after_apply(self):
        with tempfile.TemporaryDirectory(prefix="d05-acceptance-restore-") as directory:
            root = Path(directory).resolve()
            state_dir = root / "state"
            state_dir.mkdir(mode=0o700)
            os.chmod(state_dir, 0o700)
            staging = root / "staging"
            (staging / "data").mkdir(parents=True)
            database = staging / "data" / "example.sqlite"
            with contextlib.closing(sqlite3.connect(database)) as connection, connection:
                connection.execute("CREATE TABLE sample (id INTEGER)")
                connection.execute("INSERT INTO sample VALUES (1)")
            (staging / "data" / "file").write_text("fixture")
            destination = root / "destination"
            destination.mkdir()
            mapping = {"source": "data", "destination": str(destination / "data"),
                       "uid": os.geteuid(), "gid": os.getegid()}
            manifest = root / "manifest.json"
            manifest.write_text(json.dumps({"schema": 1, "staging": str(staging), "snapshot": "a" * 64,
                                            "credentialPolicy": "excluded", "mappings": [mapping],
                                            "sqlite": ["data/example.sqlite"]}))
            contract = {
                "schema": 1,
                "release": dict.fromkeys(("bundle", "manifest_digest", "trust_anchor", "trust_anchor_digest",
                                          "identity", "revision", "tag", "profile", "expected_inventory_digest",
                                          "expected_system"), "fixture"),
                "base": dict.fromkeys(("expected_system", "transition_config", "transition_sha256",
                                       "secret_manifest", "secret_checker", "inventory", "inventory_sha256",
                                       "disk_by_id", "disk_serial"), "fixture"),
                "reconcile": {name: {"executable": "fixture", "manifest": "fixture", "owner_uid": 1000}
                              for name in ("system-apps", "user-apps", "tools")},
                "restoreManifest": str(manifest), "restoreReview": "0" * 64,
                "ownerActions": {key: "completed" for key in ("login", "oauth", "mfa", "applicationVerification")},
            }
            contract_path = root / "contract.json"
            deployment_digest, scope_digest = "1" * 64, "2" * 64
            with contextlib.ExitStack() as stack:
                stack.enter_context(mock.patch.object(restore_plan.first_boot_stage_workflow,
                                                      "verified_receipt", return_value={"fixture": True}))
                stack.enter_context(mock.patch.object(cli.deployment, "input_digest", return_value=deployment_digest))
                stack.enter_context(mock.patch.object(cli.deployment, "verify", return_value=True))
                stack.enter_context(mock.patch.object(cli.reconcile, "input_digest", return_value=scope_digest))
                stack.enter_context(mock.patch.object(cli.reconcile, "inputs_in_closure", return_value=True))
                stack.enter_context(mock.patch.object(cli.reconcile, "verify", return_value=True))
                stack.enter_context(mock.patch.object(cli.reconcile, "run_user_scope", return_value=True))
                stack.enter_context(mock.patch.object(cli.restore_apply, "live_prerequisites", return_value=True))
                stack.enter_context(mock.patch.object(cli, "os", SimpleNamespace(geteuid=lambda: 0)))
                plan = restore_plan.make_plan(str(manifest), str(state_dir))
                self.assertEqual([item["integrity"] for item in plan["sqliteChecks"]], ["ok"])
                contract["restoreReview"] = plan["reviewSha256"]
                contract_path.write_text(json.dumps(contract))
                contract_digest = cli.read_contract(str(contract_path))[1]
                with state.locked_directory(str(state_dir)) as fd:
                    current = state.read(fd)
                    for name, digest in (("deployment", deployment_digest), ("system-apps", scope_digest),
                                         ("user-apps", scope_digest), ("tools", scope_digest),
                                         ("restore-apply", plan["reviewSha256"])):
                        current = state.update(fd, current, name, digest, "started")
                        current = state.update(fd, current, name, digest, "complete")

                output = io.StringIO()
                def accept():
                    with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
                        return cli.main(["--state-dir", str(state_dir), "--contract", str(contract_path),
                                         "--apply", "--confirm-contract", contract_digest])

                def republish():
                    if (destination / "data").exists():
                        shutil.rmtree(destination / "data")
                    restore_copy.copy_mapping(str(staging), plan["mappings"][0])

                def record_restore_apply():
                    with state.locked_directory(str(state_dir)) as fd:
                        current = state.read(fd)
                        current = state.update(fd, current, "restore-apply", plan["reviewSha256"], "started")
                        state.update(fd, current, "restore-apply", plan["reviewSha256"], "complete")

                republish()
                self.assertEqual(accept(), 0, output.getvalue())
                self.assertEqual(state.status(str(state_dir))["tasks"]["acceptance"]["status"], "complete")

                (destination / "data" / "example.sqlite").write_bytes(b"corrupt")
                self.assertEqual(accept(), 1, output.getvalue())
                self.assertNotEqual(state.status(str(state_dir))["tasks"]["acceptance"]["status"], "complete",
                                    output.getvalue())
                republish()
                record_restore_apply()
                self.assertEqual(accept(), 0, output.getvalue())
                self.assertEqual(state.status(str(state_dir))["tasks"]["acceptance"]["status"], "complete")

                (destination / "data" / "file").unlink()
                self.assertEqual(accept(), 1, output.getvalue())
                self.assertNotEqual(state.status(str(state_dir))["tasks"]["acceptance"]["status"], "complete",
                                    output.getvalue())
                republish()
                record_restore_apply()
                self.assertEqual(accept(), 0, output.getvalue())
                self.assertEqual(state.status(str(state_dir))["tasks"]["acceptance"]["status"], "complete")


if __name__ == "__main__":
    unittest.main()
