"""Fresh B02/B03 reconciliation checks in their intended process scope.

This module does not establish deployment approval or record first-boot
completion. The caller must first verify the approved deployment and inputs.
"""

import os
import argparse
import hashlib
import json
import pwd
from pathlib import Path
import re
import subprocess
import sys

import first_boot_base as base
import first_boot_deployment as deployment
import first_boot_state as state
import first_boot_step as step
import first_boot_vault as vault
import first_boot_version

STORE_EXEC = re.compile(r"/nix/store/[a-z0-9]{32}-[^/\s]+/bin/(flatpak-reconcile|developer-tools-reconcile)\Z")
STORE_FILE = re.compile(r"/nix/store/[a-z0-9]{32}-[^/\s]+(?:/[^\s]+)?\Z")
STORE_ROOT = re.compile(r"^(/nix/store/[a-z0-9]{32}-[^/\s]+)(?:/.*)?$")
ENV_KEYS = frozenset({"HOME", "PATH", "XDG_STATE_HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME",
                      "XDG_CACHE_HOME", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS", "TMPDIR",
                      "SSL_CERT_FILE", "NIX_SSL_CERT_FILE", "http_proxy", "https_proxy", "no_proxy",
                      "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY"})


def _environment(task):
    """Keep ordinary session settings, never shell or loader overrides."""
    result = {key: value for key, value in os.environ.items() if key in ENV_KEYS}
    if task == "system-apps":
        result["PATH"] = "/run/current-system/sw/bin"
    result["LC_ALL"] = "C"
    return result


def input_digest(*, system, task, executable, manifest, owner_uid):
    """Bind an approval to the exact scope, immutable inputs and code."""
    value = {"system": system, "task": task, "executable": executable,
             "manifest": manifest, "ownerUid": owner_uid}
    encoded = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(b"first-boot-reconcile-v1\0" + encoded
                          + first_boot_version.code_digest("first_boot_reconcile.py",
                                                           "first_boot_reconcile_worker.py")).hexdigest()


def inputs_in_closure(system, executable, manifest):
    """Require both inputs to belong to the separately approved closure."""
    if not isinstance(system, str) or not base.SYSTEM.fullmatch(system):
        raise state.StateError("invalid approved system")
    matches = [STORE_ROOT.fullmatch(value) if isinstance(value, str) else None
               for value in (executable, manifest)]
    if any(match is None for match in matches):
        raise state.StateError("reconciliation inputs must be store paths")
    if any(part in (".", "..") for value in (executable, manifest) for part in value.split("/")):
        raise state.StateError("reconciliation input traversal is forbidden")
    try:
        result = subprocess.run(["nix-store", "--query", "--requisites", system],
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=300, check=False,
                                env={"PATH": "/run/current-system/sw/bin", "LC_ALL": "C"})
        if result.returncode or len(result.stdout) > 16 * 1024 * 1024:
            return False
        requisites = set(result.stdout.decode("utf-8").splitlines())
        # A path inside an approved store object may itself be a symlink.
        # Its resolved target must also be an immutable requisite; otherwise
        # a mutable target outside the closure could replace approved inputs.
        for value, match in zip((executable, manifest), matches):
            resolved = STORE_ROOT.fullmatch(os.path.realpath(value))
            if match.group(1) not in requisites or resolved is None or resolved.group(1) not in requisites:
                return False
        return True
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        return False


def verify(*, task, executable, manifest, owner_uid):
    """Run the real reconciler's fresh plan and require an in-sync summary.

    B02/B03 plans write their own status files; no package installation is
    requested. This check must execute as root for system Flatpaks and as the
    approved non-root account for user Flatpaks and tools.
    """
    if task not in ("system-apps", "user-apps", "tools"):
        raise state.StateError("unsupported reconciliation task")
    if type(owner_uid) is not int or owner_uid <= 0:
        raise state.StateError("an explicit non-root owner UID is required")
    expected_uid = 0 if task == "system-apps" else owner_uid
    if os.geteuid() != expected_uid:
        raise state.StateError("reconciler must run in its approved scope")
    if not isinstance(executable, str) or not STORE_EXEC.fullmatch(executable):
        raise state.StateError("an immutable reconciler executable is required")
    expected_name = "developer-tools-reconcile" if task == "tools" else "flatpak-reconcile"
    if Path(executable).name != expected_name or not isinstance(manifest, str) or not STORE_FILE.fullmatch(manifest):
        raise state.StateError("reconciler or manifest does not match task")
    if any(part in (".", "..") for part in manifest.split("/")):
        raise state.StateError("manifest traversal is forbidden")
    command = [executable, "--plan", "--manifest", manifest]
    if task != "tools":
        command.append("--system" if task == "system-apps" else "--user")
    environment = _environment(task)
    try:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=300, check=False, env=environment)
        if result.returncode or len(result.stdout) > 1024 * 1024:
            return False
        lines = result.stdout.decode("utf-8").splitlines()
        summaries = [line for line in lines if line.startswith("summary: ")]
        pattern = (r"summary: installed=[0-9]+ missing=0 mismatches=0" if task == "tools"
                   else r"summary: missing=0 mismatches=0 remote_missing=0")
        if len(summaries) != 1 or not re.fullmatch(pattern, summaries[0]):
            return False
        if task != "tools":
            scope = "system" if task == "system-apps" else "user"
            if lines.count("scope: " + scope) != 1 or lines.count("mode: plan") != 1:
                return False
        return True
    except (OSError, UnicodeError, subprocess.TimeoutExpired):
        return False


def apply(*, system, task, executable, manifest, owner_uid, approval, verify_deployment):
    """Apply only an explicitly approved request, then verify with a fresh plan.

    The deployment callback must independently authenticate the release and
    check the running generation; a journal marker alone is insufficient.
    """
    expected = input_digest(system=system, task=task, executable=executable,
                            manifest=manifest, owner_uid=owner_uid)
    if not isinstance(approval, str) or approval != expected:
        raise state.StateError("exact reconciliation approval is required")
    if not callable(verify_deployment) or not verify_deployment():
        raise state.StateError("deployment is not verified")
    if not inputs_in_closure(system, executable, manifest):
        raise state.StateError("reconciliation inputs are outside the approved closure")
    arguments = dict(task=task, executable=executable, manifest=manifest, owner_uid=owner_uid)
    if verify(**arguments):
        return "already-complete"
    # Reuse verify's input and UID validation before requesting mutation; even
    # a failed plan does not relax the approved scope or command allowlist.
    if task not in ("system-apps", "user-apps", "tools") or os.geteuid() != (0 if task == "system-apps" else owner_uid):
        raise state.StateError("reconciler must run in its approved scope")
    if not verify_deployment() or not inputs_in_closure(system, executable, manifest):
        raise state.StateError("deployment or closure changed before reconciliation")
    command = [executable, "--apply", "--manifest", manifest]
    if task != "tools":
        command.append("--system" if task == "system-apps" else "--user")
    environment = _environment(task)
    try:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, timeout=1800, check=False, env=environment)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise state.StateError("reconciliation failed or timed out") from exc
    if result.returncode or not verify_deployment() or not inputs_in_closure(system, executable, manifest) or not verify(**arguments):
        raise state.StateError("reconciliation postcondition is not verified")
    return "complete"


def run_journaled(*, state_dir, system, task, executable, manifest, owner_uid,
                  approval, deployment_digest, verify_deployment, scope_verify=None, scope_apply=None):
    """Record reconciliation only after its approved live state is checked.

    The caller owns the journal and must supply a real authenticated deployment
    check, not a callback that simply trusts the recorded deployment marker.
    User-scoped work must run as the approved user, with an appropriate private
    journal; this function does not bridge user and system state directories.
    """
    digest = input_digest(system=system, task=task, executable=executable,
                          manifest=manifest, owner_uid=owner_uid)
    if approval != digest:
        raise state.StateError("exact reconciliation approval is required")
    if task not in ("system-apps", "user-apps", "tools") or not callable(verify_deployment):
        raise state.StateError("invalid reconciliation request")
    arguments = dict(task=task, executable=executable, manifest=manifest, owner_uid=owner_uid)

    if scope_verify is None:
        scope_verify = lambda: verify(**arguments)
    if scope_apply is None:
        scope_apply = lambda: apply(system=system, approval=approval,
                                    verify_deployment=verify_deployment, **arguments)

    def verify_current():
        return (verify_deployment() and inputs_in_closure(system, executable, manifest)
                and scope_verify())

    return step.run_step(state_dir, task, digest, verify=verify_current,
                         apply=scope_apply,
                         prerequisites={"deployment": (deployment_digest, verify_deployment)})


def run_user_scope(*, system, task, executable, manifest, owner_uid, approval, apply_requested):
    """Run an unprivileged worker with the account's UID, GID and home."""
    if os.geteuid() != 0 or type(owner_uid) is not int or owner_uid <= 0 or task not in ("user-apps", "tools"):
        raise state.StateError("user reconciliation requires root and an explicit non-root owner")
    try:
        account = pwd.getpwuid(owner_uid)
    except KeyError as exc:
        raise state.StateError("approved user does not exist") from exc
    if not account.pw_dir.startswith("/") or "/" in account.pw_name or account.pw_name in ("", ".", ".."):
        raise state.StateError("invalid approved user account")
    request = {"system": system, "task": task, "executable": executable, "manifest": manifest,
               "owner_uid": owner_uid, "approval": approval, "apply_requested": bool(apply_requested)}
    runtime = "/run/user/" + str(owner_uid)
    env = {"HOME": account.pw_dir, "USER": account.pw_name, "LOGNAME": account.pw_name,
           "PATH": "/etc/profiles/per-user/" + account.pw_name + "/bin:/run/current-system/sw/bin",
           "XDG_RUNTIME_DIR": runtime, "DBUS_SESSION_BUS_ADDRESS": "unix:path=" + runtime + "/bus",
           "LC_ALL": "C"}
    worker = str(Path(__file__).resolve().parent / "first_boot_reconcile_worker.py")
    def drop_privileges():
        os.initgroups(account.pw_name, account.pw_gid)
        os.setgid(account.pw_gid)
        os.setuid(owner_uid)
    try:
        result = subprocess.run([sys.executable, "-I", worker], input=json.dumps(request).encode(),
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=1800,
                                check=False, env=env, preexec_fn=drop_privileges, close_fds=True)
    except (OSError, subprocess.SubprocessError) as exc:
        raise state.StateError("user reconciliation worker failed") from exc
    if result.returncode == 0:
        return True
    if result.returncode == 1 and not apply_requested:
        return False
    raise state.StateError("user reconciliation worker did not complete")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Plan or reconcile approved Flatpaks and tools")
    for name in ("state-dir", "system", "executable", "manifest", "bundle", "manifest-digest",
                 "trust-anchor", "trust-anchor-digest", "identity", "revision", "tag", "profile",
                 "inventory", "inventory-sha256"):
        parser.add_argument("--" + name, required=True)
    parser.add_argument("--owner-uid", type=int, required=True)
    parser.add_argument("--task", choices=("system-apps", "user-apps", "tools"), default="system-apps")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--approve-digest")
    args = parser.parse_args(argv)
    if args.approve_digest and not args.apply:
        parser.error("--approve-digest requires --apply")
    try:
        request = {"system": args.system, "task": args.task, "executable": args.executable,
                   "manifest": args.manifest, "owner_uid": args.owner_uid}
        approval = input_digest(**request)
        if not args.apply:
            print(json.dumps({"schema": 1, "mode": "plan", "task": args.task,
                              "approvalDigest": approval, "system": args.system,
                              "executable": args.executable, "manifest": args.manifest,
                              "ownerUid": args.owner_uid, "deploymentVerification": "not-run",
                              "reconciliationVerification": "not-run"}))
            return 0
        release = {"bundle": args.bundle, "manifest_digest": args.manifest_digest,
                   "trust_anchor": args.trust_anchor, "trust_anchor_digest": args.trust_anchor_digest,
                   "identity": args.identity, "revision": args.revision, "tag": args.tag,
                   "profile": args.profile, "expected_system": args.system,
                   "expected_inventory_digest": args.inventory_sha256}
        def verify_release():
            vault.read_inventory(args.inventory, args.inventory_sha256)
            result = deployment.verify(**release)
            vault.read_inventory(args.inventory, args.inventory_sha256)
            return result
        scope_options = {}
        if args.task != "system-apps":
            def verify_user():
                return run_user_scope(approval=args.approve_digest, apply_requested=False, **request)
            def apply_user():
                if not verify_release() or not inputs_in_closure(args.system, args.executable, args.manifest):
                    raise state.StateError("deployment or closure changed before reconciliation")
                run_user_scope(approval=args.approve_digest, apply_requested=True, **request)
                if not verify_release() or not inputs_in_closure(args.system, args.executable, args.manifest):
                    raise state.StateError("deployment or closure changed during reconciliation")
            scope_options = {"scope_verify": verify_user, "scope_apply": apply_user}
        result = run_journaled(state_dir=args.state_dir, approval=args.approve_digest,
                               deployment_digest=deployment.input_digest(release),
                               verify_deployment=verify_release, **scope_options, **request)
        print(json.dumps({"schema": 1, "task": args.task, "result": result,
                          "approvalDigest": approval}))
        return 0
    except (OSError, TypeError, ValueError, state.StateError) as exc:
        print("first-boot reconciliation: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
