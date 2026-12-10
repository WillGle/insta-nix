"""Validation report checks for the verified release path."""

REQUIRED_CHECKS = frozenset(
    {
        "static-validation",
        "build-laptop-base",
        "build-laptop",
        "vm-storage",
        "vm-e2e",
        "runtime-smoke",
        "tool-paths",
        "runtime-loading",
        "python-pip",
        "uv-version",
        "npm-version",
        "node-version",
        "node-execute",
        "native-extension",
        "rustc-version",
        "cargo-version",
        "rust-compile",
        "rust-execute",
        "cxx-compile",
        "cxx-execute",
        "restic-init",
        "restic-backup",
        "restic-check",
        "restic-snapshot-id",
        "restic-restore",
        "restic-byte-compare",
    }
)


class CheckError(ValueError):
    """A mandatory release validation check failed."""


def check_report(report, revision):
    """Require a passing validation report for the exact revision."""
    if not isinstance(report, dict) or report.get("schema") != 1:
        raise CheckError("invalid validation report")
    if report.get("overall") != "pass" or report.get("commit") != revision:
        raise CheckError("validation is not for the selected passing revision")
    if report.get("architecture") != "x86_64-linux":
        raise CheckError("validation architecture mismatch")
    profiles = report.get("profiles")
    if not isinstance(profiles, list) or not all(
        profile in profiles for profile in ("laptop-base", "laptop")
    ):
        raise CheckError("required profile validation is missing")
    checks = report.get("checks")
    if not isinstance(checks, list):
        raise CheckError("validation checks are missing")
    found = {}
    for check in checks:
        if not isinstance(check, dict) or not isinstance(check.get("id"), str):
            raise CheckError("malformed validation check")
        name = check["id"]
        if name in found:
            raise CheckError("duplicate validation check")
        found[name] = check
        if check.get("required") is True and check.get("status") != "pass":
            raise CheckError("required validation check failed")
    for name in REQUIRED_CHECKS:
        check = found.get(name, {})
        if check.get("required") is not True or check.get("status") != "pass":
            raise CheckError("required validation evidence missing: " + name)
