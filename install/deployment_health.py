"""Bounded critical health observations; does not activate or roll back."""
import json
import os
import re
import subprocess

import deployment_contract as contract

UNIT = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.@:-]{0,190}\.(?:service|target|socket)\Z")
ENV = {"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"}


def validate_policy(policy):
    if not isinstance(policy, dict) or set(policy) != {"criticalUnits", "requireDefaultRoute"}:
        raise ValueError("invalid health policy")
    units = policy["criticalUnits"]
    if (not isinstance(units, list) or not 1 <= len(units) <= 32
            or any(not isinstance(unit, str) or not UNIT.fullmatch(unit) for unit in units)
            or len(set(units)) != len(units) or type(policy["requireDefaultRoute"]) is not bool):
        raise ValueError("invalid critical health policy")
    return policy


def assess(policy, system):
    """Observe active closure, required units and optionally a default route."""
    validate_policy(policy)
    if not isinstance(system, str) or not contract.SYSTEM.fullmatch(system):
        raise ValueError("invalid expected system")
    checks = {"active-system": "PASS" if os.path.realpath("/run/current-system") == system else "FAIL"}
    for unit in policy["criticalUnits"]:
        try:
            result = subprocess.run(["systemctl", "is-active", "--quiet", "--", unit],
                                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL, timeout=15, check=False, env=ENV)
            checks["unit:" + unit] = "PASS" if result.returncode == 0 else "FAIL"
        except (OSError, subprocess.TimeoutExpired):
            checks["unit:" + unit] = "FAIL"
    if policy["requireDefaultRoute"]:
        try:
            result = subprocess.run(["ip", "-j", "route", "show", "default"],
                                    stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                    stderr=subprocess.DEVNULL, timeout=15, check=False, env=ENV)
            routes = json.loads(result.stdout) if result.returncode == 0 and len(result.stdout) <= 65536 else []
            checks["default-route"] = "PASS" if isinstance(routes, list) and any(
                isinstance(route, dict) and isinstance(route.get("dev"), str) and route["dev"] for route in routes
            ) else "FAIL"
        except (OSError, ValueError, subprocess.TimeoutExpired):
            checks["default-route"] = "FAIL"
    else:
        checks["default-route"] = "UNKNOWN"
    return {"schema": 1, "result": "FAIL" if "FAIL" in checks.values() else "PASS",
            "checks": checks, "optional": "UNKNOWN"}
