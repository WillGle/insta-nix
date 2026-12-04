#!/usr/bin/env python3
"""Validate the scope of a proposed flake.lock update without modifying it."""
import argparse
import json
from pathlib import Path
import re
import sys

INPUTS = {"nixpkgs", "nixpkgs-unstable", "home-manager", "rofi-hub"}


def check(old, new, selected):
    if selected not in INPUTS:
        raise ValueError("unsupported input")
    if (not isinstance(old, dict) or not isinstance(new, dict)
            or set(old) != {"version", "root", "nodes"} or set(new) != set(old)
            or old.get("version") != new.get("version") or old.get("root") != new.get("root")):
        raise ValueError("lock format or root changed")
    old_nodes, new_nodes = old["nodes"], new["nodes"]
    old_root, new_root = old_nodes[old["root"]], new_nodes[new["root"]]
    if old_root != new_root:
        raise ValueError("root input mapping changed")
    node = old_root["inputs"][selected]
    if not isinstance(node, str) or node not in old_nodes or node not in new_nodes:
        raise ValueError("selected input is not a direct locked node")
    if set(old_nodes) != set(new_nodes):
        raise ValueError("lock graph changed; manual review required")
    if any(old_nodes[key] != new_nodes[key] for key in old_nodes if key != node):
        raise ValueError("other locked inputs changed")
    before, after = old_nodes[node], new_nodes[node]
    if {key: value for key, value in before.items() if key != "locked"} != {
        key: value for key, value in after.items() if key != "locked"
    }:
        raise ValueError("input configuration changed")
    for name in ("home-manager", "rofi-hub"):
        ref = new_root["inputs"][name]
        if new_nodes[ref].get("inputs", {}).get("nixpkgs") != ["nixpkgs"]:
            raise ValueError("required nixpkgs follows changed")
    revisions = [entry.get("locked", {}).get("rev") for entry in (before, after)]
    if any(not isinstance(revision, str) or not re.fullmatch(r"[0-9a-f]{40}", revision) for revision in revisions):
        raise ValueError("input revision is not an immutable commit")
    if revisions[0] == revisions[1] and before != after:
        raise ValueError("lock metadata changed without a revision change")
    for key in set(before.get("locked", {})) | set(after.get("locked", {})):
        if key not in {"rev", "narHash", "lastModified"} and before.get("locked", {}).get(key) != after.get("locked", {}).get(key):
            raise ValueError("locked input source changed")
    return {"input": selected, "oldRevision": revisions[0], "newRevision": revisions[1],
            "changed": revisions[0] != revisions[1]}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", choices=sorted(INPUTS))
    parser.add_argument("old_lock", type=Path)
    parser.add_argument("new_lock", type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(check(json.loads(args.old_lock.read_text()), json.loads(args.new_lock.read_text()), args.input)))
        return 0
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print("update candidate: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
