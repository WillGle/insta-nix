#!/usr/bin/env python3
"""D04 controller: explicit phase actions and owner-operated reboot.

All release and storage evidence must be revalidated on future resume. Never
run this controller against a real disk during development.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

import orchestration_checks as checks
import orchestration_remote as remote
import orchestration_state as journal

ROOT = Path(__file__).resolve().parent.parent
INSTALLER = ROOT / "install.sh"
INVENTORY = ROOT / "install" / "inventory.sh"
VERIFIER = ROOT / "scripts" / "verify-release.sh"


def parser():
    command = argparse.ArgumentParser(description="D04 phase controller (owner-operated reboot required)")
    command.add_argument("action", choices=("plan", "preflight", "prepare", "mount", "install", "resume", "verify-boot"))
    command.add_argument("--confirm-rebooted", help="operation UUID after an owner-operated reboot")
    command.add_argument("--bundle", required=True, help="absolute path to release bundle")
    command.add_argument("--journal-dir", required=True, help="existing private external journal directory")
    command.add_argument("--expected-inventory", required=True, help="external approved inventory identity JSON")
    command.add_argument("--trust-anchor", required=True, help="external allowed-signers file")
    command.add_argument("--trust-anchor-sha256", required=True)
    command.add_argument("--signer-identity", required=True)
    command.add_argument("--release-sha", required=True)
    command.add_argument("--stable-tag", required=True)
    command.add_argument("--manifest-sha256", required=True, help="digest received via trusted channel")
    command.add_argument("--inventory-sha256", required=True, help="approved sidecar digest")
    command.add_argument("--disk-by-id", required=True)
    command.add_argument("--disk-serial", required=True)
    command.add_argument("--backup-approval", required=True, help="non-secret operation-specific backup approval reference")
    command.add_argument("--ssh-host", required=True)
    command.add_argument("--ssh-user", required=True)
    command.add_argument("--ssh-port", required=True, type=int)
    command.add_argument("--known-hosts", required=True, help="independently trusted SSH host keys")
    command.add_argument("--known-hosts-sha256", required=True)
    command.add_argument("--remote-bundle", required=True, help="release metadata path on the installed system")
    command.add_argument("--reconnect-timeout", type=int, default=300)
    return command


def make_binding(args):
    binding = {"releaseSha": args.release_sha, "stableTag": args.stable_tag,
               "manifestSha256": args.manifest_sha256, "inventorySha256": args.inventory_sha256,
               "diskById": args.disk_by_id, "diskSerial": args.disk_serial,
               "profile": "laptop-base", "backupApproval": args.backup_approval,
               "sshHost": args.ssh_host, "sshUser": args.ssh_user, "sshPort": args.ssh_port,
               "knownHostsSha256": args.known_hosts_sha256, "remoteBundle": args.remote_bundle,
               "reconnectTimeout": args.reconnect_timeout,
               "trustAnchorSha256": args.trust_anchor_sha256, "signerIdentity": args.signer_identity}
    return journal.validate_binding(binding)


def plan(args):
    """Describe supplied inputs without reading files or contacting devices."""
    binding = make_binding(args)
    paths = {"bundle": args.bundle, "journalDirectory": args.journal_dir,
             "expectedInventory": args.expected_inventory, "trustAnchor": args.trust_anchor,
             "knownHosts": args.known_hosts}
    for name, value in paths.items():
        if (not isinstance(value, str) or not value.startswith("/") or
                any(part in (".", "..") for part in value.split("/")) or
                any(ord(char) < 32 or ord(char) == 127 for char in value)):
            raise journal.JournalError("invalid absolute plan path: " + name)
    result = {"schema": 1, "mode": "plan", "operationId": None,
              "binding": binding, "paths": paths,
              "verification": "not-run", "authorization": "not-granted",
              "pending": ["verify signed release and approved inventory",
                          "verify staging and journal are outside target disk",
                          "verify backup approval and run target preflight",
                          "obtain operation-specific destructive approval",
                          "verify prepared disk, mounts, installation and boot"]}
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


def verify_inputs(args, binding):
    """Recheck signed identity and physical separation; no target writes."""
    remote.validate_known_hosts(args.known_hosts, binding["knownHostsSha256"])
    identity = checks.verify_release(binding, args.bundle, args.expected_inventory,
                                     args.trust_anchor, args.trust_anchor_sha256,
                                     args.signer_identity, str(VERIFIER))
    checks.verify_storage(binding, args.bundle, args.journal_dir, str(INVENTORY))
    return identity


def step(fd, current, phase, result, *, approval=None, resume=False, inspected=False, reauthorize=False):
    next_state = journal.transition(current, phase, result, approval=approval,
                                    resume=resume, inspected=inspected, reauthorize=reauthorize)
    journal.write_state(fd, next_state, expected=current, approval=approval,
                        resume=resume, inspected=inspected, reauthorize=reauthorize)
    return next_state


def reconcile_preparation(args):
    """Unexposed resume inspection; never starts or retries disk preparation."""
    binding = make_binding(args)
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if (current["binding"] != binding or current["phase"] != "prepare"
                or current["result"] not in ("started", "failed")):
            raise journal.JournalError("journal is not an interrupted preparation for this operation")
        identity = verify_inputs(args, binding)
        inventory_path = str(Path(args.bundle) / "inventory.json")
        checks.verify_prepared(binding, identity, inventory_path, str(INVENTORY))
        verify_inputs(args, binding)
        return step(fd, current, "prepare", "complete", resume=True, inspected=True)


def reconcile_later_phase(args):
    """Reconcile an interrupted mount or install only when fully proven.

    This function neither mounts nor installs; partial or inconsistent state
    remains failed and is left untouched for recovery. It never formats.
    """
    binding = make_binding(args)
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if (current["binding"] != binding or current["phase"] not in ("mount", "install")
                or current["result"] not in ("started", "failed")):
            raise journal.JournalError("journal has no reconcilable mount or install phase")
        identity = verify_inputs(args, binding)
        inventory_path = str(Path(args.bundle) / "inventory.json")
        if current["phase"] == "mount":
            checks.verify_mounts(binding, identity, inventory_path, str(INVENTORY))
        else:
            checks.verify_installed(binding, identity, args.bundle, str(INVENTORY))
        verify_inputs(args, binding)
        return step(fd, current, current["phase"], "complete", resume=True, inspected=True)


def resume_readonly(args):
    """Unexposed retry for interrupted plan, release and preflight checks."""
    binding = make_binding(args)
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if current["binding"] != binding or current["phase"] not in ("plan", "release", "preflight"):
            raise journal.JournalError("journal is not a matching read-only phase")
        try:
            while True:
                phase = current["phase"]
                previously_complete = current["result"] == "complete"
                if current["result"] == "failed":
                    current = step(fd, current, phase, "started", resume=True)
                if current["result"] == "started":
                    verify_inputs(args, binding)
                    if phase == "preflight":
                        subprocess.run(["bash", str(INSTALLER), args.bundle, args.manifest_sha256,
                                        "--preflight", args.disk_by_id, args.disk_serial],
                                       check=True, stdin=subprocess.DEVNULL, timeout=600)
                        verify_inputs(args, binding)
                    current = step(fd, current, phase, "complete", resume=True)
                if phase == "preflight":
                    if previously_complete:
                        subprocess.run(["bash", str(INSTALLER), args.bundle, args.manifest_sha256,
                                        "--preflight", args.disk_by_id, args.disk_serial],
                                       check=True, stdin=subprocess.DEVNULL, timeout=600)
                        verify_inputs(args, binding)
                    return current
                following = "release" if phase == "plan" else "preflight"
                current = step(fd, current, following, "started", resume=True)
        except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError,
                subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if current["result"] in ("started", "complete"):
                try:
                    step(fd, current, current["phase"], "failed", resume=True)
                except (journal.JournalError, OSError):
                    print("error: could not record failed read-only phase", file=sys.stderr)
            raise


def resume_safe(args):
    """Reconcile inspected phases, complete mounts, or retry installation."""
    binding = make_binding(args)
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if current["binding"] != binding:
            raise journal.JournalError("operation binding differs from journal")
        phase, result = current["phase"], current["result"]
        if phase in ("prepare", "mount", "install") and result == "complete":
            identity = verify_inputs(args, binding)
            inventory_path = str(Path(args.bundle) / "inventory.json")
            if phase == "prepare":
                checks.verify_prepared(binding, identity, inventory_path, str(INVENTORY))
            elif phase == "mount":
                checks.verify_mounts(binding, identity, inventory_path, str(INVENTORY))
            else:
                checks.verify_installed(binding, identity, args.bundle, str(INVENTORY))
            verify_inputs(args, binding)
            return current
    # Reacquire the lock in the specific helper. Each helper rechecks both the
    # binding and phase, so a concurrent advance cannot authorize an operation.
    if phase in ("plan", "release", "preflight"):
        return resume_readonly(args)
    if phase == "prepare" and result in ("started", "failed"):
        return reconcile_preparation(args)
    if phase == "mount" and result in ("started", "failed"):
        return mount_prepared(args, resume=True)
    if phase == "install" and result in ("started", "failed"):
        return resume_install(args)
    raise journal.JournalError("phase requires manual recovery; no action was performed")


def prepare_with_fresh_approval(args):
    """Explicit preparation; requires two independent interactive confirmations.

    This is never a resume operation. It retains the installer's separate
    interactive serial confirmation. A caller must not retry it on a journal
    which has reached prepare, irrespective of whether it later failed.
    """
    binding = make_binding(args)
    if not sys.stdin.isatty():
        raise journal.JournalError("destructive approval requires an interactive terminal")
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if current["binding"] != binding:
            raise journal.JournalError("journal does not match an eligible preflight operation")
        if (current["phase"], current["result"]) == ("preflight", "complete"):
            current = step(fd, current, "authorization", "started")
        elif current["phase"] == "authorization" and current["result"] in ("failed", "complete"):
            current = step(fd, current, "authorization", "started", reauthorize=True)
        elif (current["phase"], current["result"]) != ("authorization", "started"):
            raise journal.JournalError("journal does not match an eligible preflight operation")
        try:
            verify_inputs(args, binding)
            subprocess.run(["bash", str(INSTALLER), args.bundle, args.manifest_sha256,
                            "--preflight", args.disk_by_id, args.disk_serial],
                           check=True, stdin=subprocess.DEVNULL, timeout=600)
            expected = "AUTHORIZE {} {} {}".format(current["operationId"],
                                                     binding["diskSerial"],
                                                     binding["manifestSha256"])
            response = input("Type {} to approve this disk preparation: ".format(expected))
            if response != expected:
                raise journal.JournalError("destructive approval did not match operation")
            # Revalidate immediately after human approval and before invoking
            # the installer; the installer performs its own checks again.
            verify_inputs(args, binding)
            current = step(fd, current, "authorization", "complete")
            approval = {"operationId": current["operationId"],
                        "diskSerial": binding["diskSerial"],
                        "manifestSha256": binding["manifestSha256"]}
            current = step(fd, current, "prepare", "started", approval=approval)
            subprocess.run(["bash", str(INSTALLER), args.bundle, args.manifest_sha256,
                            "--prepare-disk", args.disk_by_id, args.disk_serial],
                           check=True, timeout=1800)
            identity = verify_inputs(args, binding)
            checks.verify_prepared(binding, identity, str(Path(args.bundle) / "inventory.json"), str(INVENTORY))
            current = step(fd, current, "prepare", "complete")
        except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError, EOFError,
                subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if current["result"] == "started":
                try:
                    step(fd, current, current["phase"], "failed")
                except (journal.JournalError, OSError):
                    print("error: could not record failed phase", file=sys.stderr)
            raise
        return current


def mount_prepared(args, *, resume=False):
    """Mount only missing, revalidated filesystems; never unmount or format."""
    binding = make_binding(args)
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if current["binding"] != binding:
            raise journal.JournalError("journal binding differs from operation")
        phase, result = current["phase"], current["result"]
        if not ((phase, result) == ("prepare", "complete") or
                (resume and phase == "mount" and result in ("started", "failed"))):
            raise journal.JournalError("journal is not eligible for mounting")
        inventory_path = str(Path(args.bundle) / "inventory.json")
        identity = verify_inputs(args, binding)
        # Inspect before even changing a failed journal: existing mounts must
        # be a precise prefix of the approved root, ESP and Vault devices.
        progress, paths, devices = checks.inspect_mount_progress(binding, identity, inventory_path, str(INVENTORY))
        if phase == "prepare":
            current = step(fd, current, "mount", "started")
        elif result == "failed":
            current = step(fd, current, "mount", "started", resume=True, inspected=True)
        try:
            while progress < 3:
                identity = verify_inputs(args, binding)
                actual, paths, devices = checks.inspect_mount_progress(binding, identity, inventory_path, str(INVENTORY))
                if actual != progress:
                    raise checks.CheckError("mount state changed during inspection")
                if progress == 0:
                    root_fd = os.open("/mnt", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
                    try:
                        if os.listdir(root_fd):
                            raise checks.CheckError("/mnt is not empty")
                    finally:
                        os.close(root_fd)
                    command = ["mount", "-t", "ext4", "--", paths["/mnt"], "/mnt"]
                elif progress == 1:
                    checks.make_empty_mountpoint("/mnt", "boot")
                    command = ["mount", "-t", "vfat", "--", paths["/mnt/boot"], "/mnt/boot"]
                else:
                    checks.make_empty_mountpoint("/mnt", "vault")
                    command = ["mount", "-t", "ext4", "-o", "ro,noload", "--", paths["/mnt/vault"], "/mnt/vault"]
                subprocess.run(command, check=True, stdin=subprocess.DEVNULL, timeout=60)
                actual, paths, devices = checks.inspect_mount_progress(binding, identity, inventory_path, str(INVENTORY))
                if actual != progress + 1:
                    raise checks.CheckError("mount postcondition failed")
                progress = actual
            verify_inputs(args, binding)
            checks.verify_mounts(binding, identity, inventory_path, str(INVENTORY))
            current = step(fd, current, "mount", "complete")
        except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError,
                subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if current["result"] == "started":
                try:
                    step(fd, current, current["phase"], "failed")
                except (journal.JournalError, OSError):
                    print("error: could not record failed mount phase", file=sys.stderr)
            raise
        return current


def install_with_verified_mounts(args):
    """Explicit installation step; requires already mounted verified targets.

    This step never mounts or unmounts anything.
    It cannot be used to retry a started or failed installation.
    """
    binding = make_binding(args)
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if current["binding"] != binding or (current["phase"], current["result"]) != ("mount", "complete"):
            raise journal.JournalError("journal is not at completed mount for this operation")
        try:
            identity = verify_inputs(args, binding)
            inventory_path = str(Path(args.bundle) / "inventory.json")
            checks.verify_mounts(binding, identity, inventory_path, str(INVENTORY))
            current = step(fd, current, "install", "started")
            identity = verify_inputs(args, binding)
            checks.verify_mounts(binding, identity, inventory_path, str(INVENTORY))
            subprocess.run(["bash", str(INSTALLER), args.bundle, args.manifest_sha256,
                            "--install-mounted", args.disk_by_id, args.disk_serial],
                           check=True, stdin=subprocess.DEVNULL, timeout=7200)
            identity = verify_inputs(args, binding)
            checks.verify_installed(binding, identity, args.bundle, str(INVENTORY))
            current = step(fd, current, "install", "complete")
        except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError,
                subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if current["result"] == "started":
                try:
                    step(fd, current, current["phase"], "failed")
                except (journal.JournalError, OSError):
                    print("error: could not record failed phase", file=sys.stderr)
            raise
        return current


def resume_install(args):
    """Resume installation without ever invoking disk preparation or mounts.

    If postconditions already hold, only reconcile the journal. Otherwise,
    rerun the existing install-mounted mode after fresh release and mount
    checks; it independently rechecks target, Vault, closure and checkout.
    """
    binding = make_binding(args)
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if (current["binding"] != binding or current["phase"] != "install"
                or current["result"] not in ("started", "failed")):
            raise journal.JournalError("journal is not an interrupted installation")
        identity = verify_inputs(args, binding)
        inventory_path = str(Path(args.bundle) / "inventory.json")
        checks.verify_mounts(binding, identity, inventory_path, str(INVENTORY))
        try:
            checks.verify_installed(binding, identity, args.bundle, str(INVENTORY))
        except checks.CheckError:
            # Never use a failed installed-state inspection as authorization
            # by itself. Revalidate all inputs and mounts before a retry.
            identity = verify_inputs(args, binding)
            checks.verify_mounts(binding, identity, inventory_path, str(INVENTORY))
            if current["result"] == "failed":
                current = step(fd, current, "install", "started", resume=True, inspected=True)
            try:
                subprocess.run(["bash", str(INSTALLER), args.bundle, args.manifest_sha256,
                                "--install-mounted", args.disk_by_id, args.disk_serial],
                               check=True, stdin=subprocess.DEVNULL, timeout=7200)
                identity = verify_inputs(args, binding)
                checks.verify_installed(binding, identity, args.bundle, str(INVENTORY))
            except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError,
                    subprocess.CalledProcessError, subprocess.TimeoutExpired):
                if current["result"] == "started":
                    try:
                        step(fd, current, "install", "failed")
                    except (journal.JournalError, OSError):
                        print("error: could not record failed install phase", file=sys.stderr)
                raise
            return step(fd, current, "install", "complete")
        verify_inputs(args, binding)
        return step(fd, current, "install", "complete", resume=True, inspected=True)


def verify_boot_after_reboot(args):
    """Verify boot over strict SSH; never initiates a reboot.

    The journal and release staging must still be on locally inspectable
    storage physically separate from the target. A remote-only controller
    without target disk visibility is deliberately not accepted yet.
    """
    binding = make_binding(args)
    if not args.confirm_rebooted:
        raise journal.JournalError("operation UUID confirmation is required after owner-operated reboot")
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.read_state(fd)
        if current["binding"] != binding or current["operationId"] != args.confirm_rebooted:
            raise journal.JournalError("reboot confirmation or operation binding differs from journal")
        phase, result = current["phase"], current["result"]
        if (phase, result) == ("install", "complete"):
            current = step(fd, current, "reconnect", "started")
        elif (phase, result) == ("reconnect", "complete"):
            current = step(fd, current, "verify", "started")
        elif phase in ("reconnect", "verify", "handoff") and result == "failed":
            current = step(fd, current, phase, "started", resume=True)
        elif (phase in ("reconnect", "verify", "handoff") and result == "started") or (phase, result) in (("verify", "complete"), ("handoff", "complete")):
            pass
        else:
            raise journal.JournalError("journal is not eligible for boot verification")
        try:
            verify_inputs(args, binding)
            checks.verify_booted_identity(binding, args.bundle, str(INVENTORY))
            remote.reconnect_and_verify(host=binding["sshHost"], user=binding["sshUser"],
                port=binding["sshPort"], remote_bundle=binding["remoteBundle"],
                manifest_sha256=binding["manifestSha256"], inventory_sha256=binding["inventorySha256"],
                disk_by_id=binding["diskById"], disk_serial=binding["diskSerial"],
                release_sha=binding["releaseSha"], known_hosts=args.known_hosts,
                known_hosts_sha256=binding["knownHostsSha256"], timeout=binding["reconnectTimeout"])
            verify_inputs(args, binding)
            checks.verify_booted_identity(binding, args.bundle, str(INVENTORY))
            if current["phase"] == "reconnect":
                current = step(fd, current, "reconnect", "complete")
                current = step(fd, current, "verify", "started")
            if current["phase"] == "verify" and current["result"] == "started":
                current = step(fd, current, "verify", "complete")
            if current["phase"] == "verify":
                current = step(fd, current, "handoff", "started")
            if current["phase"] == "handoff" and current["result"] == "started":
                current = step(fd, current, "handoff", "complete")
        except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError,
                subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if current["result"] in ("started", "complete") and current["phase"] in ("reconnect", "verify", "handoff"):
                try:
                    step(fd, current, current["phase"], "failed", resume=True)
                except (journal.JournalError, OSError):
                    print("error: could not record failed boot verification phase", file=sys.stderr)
            raise
        return current


def preflight(args):
    """Create a new operation and complete read-only preflight only.

    This deliberately cannot prepare or mount disks, install, reboot, or
    resume. Existing journals are never replaced. Explicit backup approval is
    a reference, not evidence of backup contents or authorization to format.
    """
    binding = make_binding(args)
    # Validate before creating a lock or journal on the specified filesystem.
    verify_inputs(args, binding)
    with journal.locked_directory(args.journal_dir) as fd:
        current = journal.new_state(binding)
        journal.write_state(fd, current)
        try:
            current = step(fd, current, "plan", "complete")
            current = step(fd, current, "release", "started")
            verify_inputs(args, binding)
            current = step(fd, current, "release", "complete")
            current = step(fd, current, "preflight", "started")
            # The existing preflight is read-only and fails closed on unsafe
            # target, staging, mounts, swap, holders, live media and Vault.
            subprocess.run(["bash", str(INSTALLER), args.bundle, args.manifest_sha256,
                            "--preflight", args.disk_by_id, args.disk_serial],
                           check=True, stdin=subprocess.DEVNULL, timeout=600)
            # Catch bundle/identity changes before recording success.
            verify_inputs(args, binding)
            current = step(fd, current, "preflight", "complete")
        except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError,
                subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if current["result"] == "started":
                try:
                    step(fd, current, current["phase"], "failed")
                except (journal.JournalError, OSError):
                    print("error: could not record failed phase", file=sys.stderr)
            raise
        print(json.dumps({"operationId": current["operationId"], "phase": current["phase"],
                          "result": current["result"], "installation": "incomplete"}))
        print("Preflight complete; select the next explicit phase after reviewing the operation.", file=sys.stderr)
        return 1


def main(argv=None):
    args = parser().parse_args(argv)
    try:
        if args.confirm_rebooted and args.action != "verify-boot":
            raise journal.JournalError("--confirm-rebooted is only valid with --verify-boot")
        if args.action == "plan":
            return plan(args)
        if args.action == "resume":
            current = resume_safe(args)
            print(json.dumps({"operationId": current["operationId"], "phase": current["phase"],
                              "result": current["result"], "installation": "incomplete"}))
            print("Resume completed; review the phase and continue with the next explicit action.", file=sys.stderr)
            return 1
        if args.action == "preflight":
            return preflight(args)
        actions = {"prepare": prepare_with_fresh_approval, "mount": mount_prepared,
                   "install": install_with_verified_mounts, "verify-boot": verify_boot_after_reboot}
        current = actions[args.action](args)
        installation = "base-verified" if args.action == "verify-boot" else "incomplete"
        print(json.dumps({"operationId": current["operationId"], "phase": current["phase"],
                          "result": current["result"], "installation": installation}))
        if args.action != "verify-boot":
            print("Phase complete; owner-operated reboot and boot verification remain pending.", file=sys.stderr)
            return 1
        print("Base verified; workstation provisioning remains a separate handoff.", file=sys.stderr)
        return 0
    except (checks.CheckError, journal.JournalError, remote.RemoteError, OSError,
            subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
        print("error: orchestration phase failed: " + str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
