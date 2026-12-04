#!/usr/bin/env python3
"""Update-candidate fixtures never access the network or mutate the repository."""
import copy
import importlib.util
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("candidate", ROOT / "scripts/check-update-candidate.py")
candidate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(candidate)


class UpdateCandidate(unittest.TestCase):
    def setUp(self):
        self.old = json.loads((ROOT / "flake.lock").read_text())

    def test_one_revision_or_no_change_and_reject_unrelated_changes(self):
        for name in sorted(candidate.INPUTS):
            with self.subTest(name=name):
                new = copy.deepcopy(self.old)
                node = new["nodes"][new["root"]]["inputs"][name]
                revision = new["nodes"][node]["locked"]["rev"]
                self.assertFalse(candidate.check(self.old, new, name)["changed"])
                new["nodes"][node]["locked"]["rev"] = "a" * 40 if revision != "a" * 40 else "b" * 40
                self.assertTrue(candidate.check(self.old, new, name)["changed"])
                new["nodes"]["root"]["inputs"]["nixpkgs"] = "other"
                with self.assertRaises(ValueError):
                    candidate.check(self.old, new, name)

    def test_rejects_unrelated_node_metadata_and_source_changes(self):
        new = copy.deepcopy(self.old)
        new["nodes"]["nixpkgs"]["locked"]["rev"] = "a" * 40
        new["nodes"]["nixpkgs"]["locked"]["repo"] = "different"
        with self.assertRaises(ValueError):
            candidate.check(self.old, new, "nixpkgs")

    def test_rejects_graph_follows_and_input_changes(self):
        for change in ("graph", "follows", "unrelated", "unsupported"):
            with self.subTest(change=change):
                new = copy.deepcopy(self.old)
                selected = "nixpkgs"
                if change == "graph":
                    new["nodes"]["unexpected"] = {}
                elif change == "follows":
                    new["nodes"]["home-manager"]["inputs"]["nixpkgs"] = ["nixpkgs-unstable"]
                elif change == "unrelated":
                    new["nodes"]["rofi-hub"]["locked"]["rev"] = "a" * 40
                else:
                    selected = "sops-nix"
                with self.assertRaises(ValueError):
                    candidate.check(self.old, new, selected)
        new = copy.deepcopy(self.old)
        new["unexpected"] = True
        with self.assertRaises(ValueError):
            candidate.check(self.old, new, "nixpkgs")
        new = copy.deepcopy(self.old)
        new["nodes"]["nixpkgs"]["locked"]["narHash"] = "sha256-incorrect"
        with self.assertRaises(ValueError):
            candidate.check(self.old, new, "nixpkgs")


if __name__ == "__main__":
    unittest.main()
