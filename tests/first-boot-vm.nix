{ pkgs, ... }:
let
  keys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  fakeFlatpak = pkgs.writeShellScriptBin "flatpak-reconcile" ''
    set -eu
    test "$(${pkgs.coreutils}/bin/id -u)" = 1500
    if test -e /tmp/d05-network-down; then exit 1; fi
    printf '%s\n' 'scope: user' 'mode: plan' 'summary: missing=0 mismatches=0 remote_missing=0'
  '';
  fakeManifest = pkgs.writeText "first-boot-vm-manifest.json" ''{"schema":1,"apps":[],"remotes":{}}'';
  fakeSystemFlatpak = pkgs.writeShellScriptBin "flatpak-reconcile" ''
    set -eu
    test "$(${pkgs.coreutils}/bin/id -u)" = 0
    printf '%s\n' 'scope: system' 'mode: plan' 'summary: missing=0 mismatches=0 remote_missing=0'
  '';
  fakeTools = pkgs.writeShellScriptBin "developer-tools-reconcile" ''
    set -eu
    test "$(${pkgs.coreutils}/bin/id -u)" = 1500
    printf '%s\n' 'summary: installed=0 missing=0 mismatches=0'
  '';
  missingSecretChecker = pkgs.writeShellScriptBin "secret-check" "exit 1";
  missingSnapshotTool = pkgs.writeShellScriptBin "insta-nix-data" ''
    test "$1" = restore
    test "$2" = ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff
    exit 1
  '';
  realDataTool = pkgs.writeShellScriptBin "insta-nix-data" ''
    export PATH=${
      pkgs.lib.makeBinPath [
        pkgs.coreutils
        pkgs.findutils
        pkgs.gnugrep
        pkgs.gnused
        pkgs.jq
        pkgs.restic
        pkgs.util-linux
      ]
    }
    exec ${pkgs.bash}/bin/bash ${../install/data.sh} "$@"
  '';
  driver = pkgs.writeText "first-boot-vm-driver.py" ''
    import os
    import json
    import hashlib
    import pathlib
    import pwd
    import sqlite3
    import sys
    from unittest import mock
    package = pathlib.Path("/run/current-system/sw/bin/insta-nix-first-boot-deployment").resolve().parents[1]
    sys.path.insert(0, str(package / "lib/insta-nix-first-boot/install"))
    import first_boot_deployment as deployment
    import first_boot_acceptance_cli as acceptance_cli
    import first_boot_reconcile as reconcile
    import first_boot_integrity as integrity
    import first_boot_restore as restore
    import first_boot_restore_copy as restore_copy
    import first_boot_restore_apply as restore_apply
    import first_boot_restore_plan as restore_plan
    import first_boot_restore_stage as restore_stage
    import first_boot_stage_workflow as workflow
    import first_boot_secrets as secrets
    import first_boot_state as state
    import first_boot_step as step
    import first_boot_vault as vault

    directory = "/var/lib/d05-fixture"
    if sys.argv[1] == "init":
        os.mkdir(directory, 0o700)
        os.mkdir(directory + "/stage", 0o700)
        os.mkdir(directory + "/stage/data", 0o755)
        pathlib.Path(directory + "/stage/data/fixture.txt").write_text("synthetic data")
        database = sqlite3.connect(directory + "/stage/data/fixture.sqlite")
        database.execute("CREATE TABLE fixture (value TEXT)")
        database.execute("INSERT INTO fixture VALUES ('synthetic')")
        database.commit()
        database.close()
        os.mkdir(directory + "/stage/partial", 0o755)
        pathlib.Path(directory + "/stage/partial/first").write_text("first")
        pathlib.Path(directory + "/stage/partial/second").write_text("second")
        pathlib.Path(directory + "/secret-manifest.json").write_text(json.dumps({
            "schema": 1, "backend": "sops-nix", "secrets": [{"name": "fixture", "required": True,
            "path": "/run/secrets/fixture", "purpose": "fixture", "application": "fixture"}]}))
        try:
            restore_stage.stage(data_tool="${realDataTool}/bin/insta-nix-data", snapshot="f" * 64,
                                destination=directory + "/missing-snapshot",
                                environment={"RESTIC_REPOSITORY": "/mnt/d05-backup/repository",
                                             "RESTIC_PASSWORD_FILE": "/var/lib/d05-fixture-password",
                                             "RESTIC_CACHE_DIR": "/var/cache/d05-restic",
                                             "INSTA_NIX_BACKUP_REPOSITORY_ID": pathlib.Path("/var/lib/d05-repository-id").read_text().strip()})
            raise AssertionError("missing real snapshot was accepted")
        except restore.RestorePlanError:
            pass
        assert os.path.isdir(directory + "/missing-snapshot")
        assert not os.listdir(directory + "/missing-snapshot")
        with state.locked_directory(directory) as fd:
            value = state.read(fd)
            for task, digest in (("base", "a" * 64), ("secrets", "b" * 64), ("vault", "c" * 64)):
                value = state.update(fd, value, task, digest, "started")
                value = state.update(fd, value, task, digest, "complete")
        snapshot = pathlib.Path("/var/lib/d05-snapshot-id").read_text().strip()
        environment = {"RESTIC_REPOSITORY": "/mnt/d05-backup/repository",
                       "RESTIC_PASSWORD_FILE": "/var/lib/d05-fixture-password",
                       "RESTIC_CACHE_DIR": "/var/cache/d05-restic",
                       "INSTA_NIX_BACKUP_REPOSITORY_ID": pathlib.Path("/var/lib/d05-repository-id").read_text().strip()}
        prerequisites = {"secrets": ("b" * 64, lambda: True), "vault": ("c" * 64, lambda: True)}
        assert workflow.run(state_dir=directory, data_tool="${realDataTool}/bin/insta-nix-data", snapshot=snapshot,
                            destination=directory + "/verified-snapshot", environment=environment,
                            prerequisites=prerequisites) == "complete"
        workflow.verified_receipt(directory, snapshot, directory + "/verified-snapshot")
        assert pathlib.Path(directory + "/verified-snapshot/var/lib/d05-backup-source/data.txt").read_text() == "backup fixture"
        user = pwd.getpwnam("fixture")
        manifest = directory + "/restore-contract.json"
        pathlib.Path(manifest).write_text(json.dumps({"schema": 1, "staging": directory + "/verified-snapshot",
            "snapshot": snapshot, "credentialPolicy": "excluded",
            "sqlite": ["var/lib/d05-backup-source/fixture.sqlite"], "mappings": [{
                "source": "var/lib/d05-backup-source", "destination": "/home/fixture/from-backup",
                "uid": user.pw_uid, "gid": user.pw_gid}]}))
        review = restore_plan.make_plan(manifest, directory)["reviewSha256"]
        apply_args = [manifest, "--state-dir", directory, "--apply-review", review,
                      "--expected-system", "fixture", "--secret-manifest", "fixture", "--secret-checker", "fixture",
                      "--inventory", "fixture", "--inventory-sha256", "fixture", "--disk-by-id", "fixture",
                      "--disk-serial", "fixture"]
        assert not os.path.exists("/home/fixture/from-backup")
        with mock.patch.object(restore_apply, "live_prerequisites", return_value=True):
            assert restore_apply.main(apply_args) == 1
            assert restore_plan.main([manifest, "--state-dir", directory, "--approve-review", review]) == 0
            assert restore_apply.main(apply_args) == 0
            assert restore_apply.main(apply_args) == 0
        assert integrity.verify_sqlite("/home/fixture", "from-backup/fixture.sqlite")["integrity"] == "ok"
        user = pwd.getpwnam("fixture")
        selected = {"source": "data", "destination": "/home/fixture/restored",
                    "uid": user.pw_uid, "gid": user.pw_gid}
        mapping = restore.plan(directory + "/stage", [selected])["mappings"][0]
        restore_copy.copy_mapping(directory + "/stage", mapping)
        assert restore_copy.matches_mapping(directory + "/stage", mapping)
        restored_file = "/home/fixture/restored/fixture.txt"
        os.chown(restored_file, 0, 0)
        assert not restore_copy.matches_mapping(directory + "/stage", mapping)
        os.chown(restored_file, user.pw_uid, user.pw_gid)
        assert restore_copy.matches_mapping(directory + "/stage", mapping)
        try:
            restore_copy.copy_mapping(directory + "/stage", mapping)
            raise AssertionError("existing target was accepted for copying")
        except restore.RestorePlanError:
            pass
        partial_target = "/home/fixture/partial-restored"
        partial = restore.plan(directory + "/stage", [{"source": "partial", "destination": partial_target,
                                                         "uid": user.pw_uid, "gid": user.pw_gid}])["mappings"][0]
        original = restore_copy._copy_file
        def interrupted(source_fd, destination_fd, name, info, uid, gid):
            if name == "second":
                raise OSError("synthetic interrupted restore")
            return original(source_fd, destination_fd, name, info, uid, gid)
        try:
            with mock.patch.object(restore_copy, "_copy_file", side_effect=interrupted):
                restore_copy.copy_mapping(directory + "/stage", partial)
            raise AssertionError("interrupted restore was accepted")
        except OSError:
            pass
        assert not os.path.lexists(partial_target)
        restore_copy.copy_mapping(directory + "/stage", partial)
    report = state.status(directory)
    assert report["tasks"]["base"]["status"] == "complete"
    assert report["tasks"]["restore-apply"]["status"] == "complete"
    if sys.argv[1] == "init":
        assert report["tasks"]["acceptance"]["status"] == "pending"
    signed = pathlib.Path("/var/lib/d05-signed-fixture")
    bundle = signed / "bundle"
    trust = signed / "allowed-signers"
    release_args = {"bundle": str(bundle), "manifest_digest": (signed / "manifest-sha256").read_text().strip(),
                    "trust_anchor": str(trust), "trust_anchor_digest": hashlib.sha256(trust.read_bytes()).hexdigest(),
                    "identity": "d02-test", "revision": "1" * 40, "tag": "release-stable-test", "profile": "laptop",
                    "expected_inventory_digest": hashlib.sha256((bundle / "inventory.json").read_bytes()).hexdigest(),
                    "expected_system": os.path.realpath("/run/booted-system")}
    assert deployment.verify(**release_args)
    if sys.argv[1] == "init":
        metadata = bundle / "release.json"
        original_metadata = metadata.read_bytes()
        metadata.write_bytes(original_metadata + b"tampered")
        assert not deployment.verify(**release_args)
        metadata.write_bytes(original_metadata)
        def verified_release():
            return deployment.verify(**release_args)
        deployment_digest = deployment.input_digest(release_args)
        def no_activation():
            raise AssertionError("fixture must not activate a generation")
        assert step.run_step(directory, "deployment", deployment_digest, verify=verified_release,
                             apply=no_activation, prerequisites={"base": ("a" * 64, lambda: True),
                             "secrets": ("b" * 64, lambda: True), "vault": ("c" * 64, lambda: True)}) == "complete"
    if sys.argv[1] != "init":
        review = report["tasks"]["restore-review"]["inputDigest"]
        apply_args = [directory + "/restore-contract.json", "--state-dir", directory, "--apply-review", review,
                      "--expected-system", "fixture", "--secret-manifest", "fixture", "--secret-checker", "fixture",
                      "--inventory", "fixture", "--inventory-sha256", "fixture", "--disk-by-id", "fixture",
                      "--disk-serial", "fixture"]
        restored = pathlib.Path("/home/fixture/from-backup/data.txt")
        before = restored.stat().st_mtime_ns
        with mock.patch.object(restore_apply, "live_prerequisites", return_value=True):
            assert restore_apply.main(apply_args) == 0
        assert restored.stat().st_mtime_ns == before
    assert pathlib.Path(directory + "/verified-snapshot/var/lib/d05-backup-source/data.txt").read_text() == "backup fixture"
    assert pathlib.Path("/home/fixture/from-backup/data.txt").read_text() == "backup fixture"
    assert integrity.verify_sqlite("/home/fixture", "from-backup/fixture.sqlite")["integrity"] == "ok"
    secret_manifest = directory + "/secret-manifest.json"
    assert not secrets.verify("${missingSecretChecker}/bin/secret-check", secret_manifest,
                              secrets.manifest_bytes(secret_manifest))
    assert not vault.verify(directory + "/missing-inventory", "d" * 64, "/dev/disk/by-id/missing", "fixture")
    try:
        restore_stage.stage(data_tool="/nix/store/" + "e" * 32 + "-fixture/bin/insta-nix-data",
                            snapshot="invalid", destination=directory + "/unused", environment={})
        raise AssertionError("invalid snapshot ID was accepted")
    except restore.RestorePlanError:
        pass
    try:
        restore_stage.stage(data_tool="${missingSnapshotTool}/bin/insta-nix-data",
                            snapshot="f" * 64, destination=directory + "/unused",
                            environment={"RESTIC_REPOSITORY": "fixture", "RESTIC_PASSWORD_FILE": "/fixture/password"})
        raise AssertionError("failed snapshot restore was accepted")
    except restore.RestorePlanError:
        pass
    assert not os.path.lexists(directory + "/unused")
    user = pwd.getpwnam("fixture")
    selected = {"source": "data", "destination": "/home/fixture/restored",
                "uid": user.pw_uid, "gid": user.pw_gid}
    mapping = restore.plan(directory + "/stage", [selected])["mappings"][0]
    assert mapping["status"] == "conflict"
    assert restore_copy.matches_mapping(directory + "/stage", mapping)
    assert pathlib.Path("/home/fixture/restored/fixture.txt").stat().st_uid == 1500
    assert integrity.verify_sqlite("/home/fixture", "restored/fixture.sqlite")["integrity"] == "ok"
    assert pathlib.Path("/home/fixture/restored/fixture.sqlite").stat().st_uid == 1500
    assert pathlib.Path("/home/fixture/partial-restored/second").read_text() == "second"
    clean = reconcile.run_user_scope(
        system="/nix/store/" + "b" * 32 + "-nixos-system-fixture", task="user-apps",
        executable="${fakeFlatpak}/bin/flatpak-reconcile", manifest="${fakeManifest}",
        owner_uid=1500, approval="c" * 64, apply_requested=False)
    assert clean == (sys.argv[1] != "offline")
    system = os.path.realpath("/run/booted-system")
    apps = {
        "system-apps": {"executable": "${fakeSystemFlatpak}/bin/flatpak-reconcile", "manifest": "${fakeManifest}", "owner_uid": 1500},
        "user-apps": {"executable": "${fakeFlatpak}/bin/flatpak-reconcile", "manifest": "${fakeManifest}", "owner_uid": 1500},
        "tools": {"executable": "${fakeTools}/bin/developer-tools-reconcile", "manifest": "${fakeManifest}", "owner_uid": 1500},
    }
    if sys.argv[1] != "offline":
        for task, item in apps.items():
            request = {"system": system, "task": task, **item}
            approval = reconcile.input_digest(**request)
            options = {}
            if task != "system-apps":
                options["scope_verify"] = lambda request=request, approval=approval: reconcile.run_user_scope(
                    **request, approval=approval, apply_requested=False)
                options["scope_apply"] = no_activation if sys.argv[1] == "init" else lambda: (_ for _ in ()).throw(AssertionError("unexpected apply"))
            result = reconcile.run_journaled(state_dir=directory, approval=approval,
                deployment_digest=deployment.input_digest(release_args),
                verify_deployment=lambda: deployment.verify(**release_args), **options, **request)
            assert result in ("complete", "already-complete")
    contract_path = pathlib.Path(directory + "/acceptance.json")
    if sys.argv[1] == "init":
        base_inputs = {"expected_system": "fixture", "transition_config": None, "transition_sha256": None,
                       "secret_manifest": "fixture", "secret_checker": "fixture", "inventory": "fixture",
                       "inventory_sha256": release_args["expected_inventory_digest"], "disk_by_id": "fixture", "disk_serial": "fixture"}
        contract = {"schema": 1, "release": release_args, "base": base_inputs, "reconcile": apps,
                    "restoreManifest": directory + "/restore-contract.json",
                    "restoreReview": state.status(directory)["tasks"]["restore-review"]["inputDigest"],
                    "ownerActions": {"login": "not-applicable", "oauth": "not-applicable", "mfa": "pending",
                                     "applicationVerification": "completed"}}
        contract_path.write_text(json.dumps(contract))
        pending_digest = hashlib.sha256(contract_path.read_bytes()).hexdigest()
        with mock.patch.object(restore_apply, "live_prerequisites", return_value=True):
            assert acceptance_cli.main(["--state-dir", directory, "--contract", str(contract_path), "--apply",
                                        "--confirm-contract", pending_digest]) == 1
        assert state.status(directory)["tasks"]["acceptance"]["status"] == "pending"
        contract["ownerActions"]["mfa"] = "not-applicable"
        contract_path.write_text(json.dumps(contract))
    acceptance_digest = hashlib.sha256(contract_path.read_bytes()).hexdigest()
    with mock.patch.object(restore_apply, "live_prerequisites", return_value=True):
        acceptance_result = acceptance_cli.main(["--state-dir", directory, "--contract", str(contract_path), "--apply",
                                                  "--confirm-contract", acceptance_digest])
    assert acceptance_result == (1 if sys.argv[1] == "offline" else 0)
    acceptance_status = state.status(directory)["tasks"]["acceptance"]["status"]
    assert acceptance_status != "complete" if sys.argv[1] == "offline" else acceptance_status == "complete"
  '';
in
{
  name = "first-boot-journal-and-user-scope";
  globalTimeout = 900;
  nodes.machine = { ... }: {
    imports = [ ../modules/system/first-boot.nix ];
    instaNix.firstBoot = {
      enable = true;
      expectedBaseSystem = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-fixture";
    };
    virtualisation.emptyDiskImages = [
      {
        size = 256;
        driveConfig.deviceExtraOpts.serial = "d05-backup";
      }
    ];
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        UsePAM = false;
      };
    };
    users.users.fixture = {
      isNormalUser = true;
      uid = 1500;
      createHome = true;
      initialPassword = "fixture";
      openssh.authorizedKeys.keys = [ keys.snakeOilEd25519PublicKey ];
    };
    environment.systemPackages = [
      pkgs.python3
      pkgs.restic
      pkgs.jq
      pkgs.e2fsprogs
      pkgs.sqlite
      pkgs.openssh
    ];
    system.extraDependencies = [
      fakeFlatpak
      fakeSystemFlatpak
      fakeTools
      fakeManifest
      missingSecretChecker
      missingSnapshotTool
      realDataTool
      ../install
    ];
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("sshd.service")
    machine.succeed("bash ${./release-publishing-test.sh} --export-fixture /var/lib/d05-signed-fixture --system $(readlink -f /run/booted-system)")
    machine.fail("systemctl start insta-nix-first-boot-base.service")
    machine.succeed("systemctl is-active multi-user.target",
                    "insta-nix-first-boot-status | grep -F '\"status\": \"failed\"'")
    machine.succeed("udevadm settle", "mkfs.ext4 -F /dev/disk/by-id/virtio-d05-backup",
                    "mkdir -p /mnt/d05-backup", "mount /dev/disk/by-id/virtio-d05-backup /mnt/d05-backup",
                    "printf fixture-password > /var/lib/d05-fixture-password", "chmod 600 /var/lib/d05-fixture-password",
                    "RESTIC_REPOSITORY=/mnt/d05-backup/repository RESTIC_PASSWORD_FILE=/var/lib/d05-fixture-password restic init",
                    "RESTIC_REPOSITORY=/mnt/d05-backup/repository RESTIC_PASSWORD_FILE=/var/lib/d05-fixture-password restic cat config | jq -r .id > /var/lib/d05-repository-id",
                    "mkdir -p /var/lib/d05-backup-source", "printf 'backup fixture' > /var/lib/d05-backup-source/data.txt",
                    "sqlite3 /var/lib/d05-backup-source/fixture.sqlite 'CREATE TABLE fixture (id INTEGER); INSERT INTO fixture VALUES (1);'",
                    "RESTIC_REPOSITORY=/mnt/d05-backup/repository RESTIC_PASSWORD_FILE=/var/lib/d05-fixture-password restic backup /var/lib/d05-backup-source",
                    "RESTIC_REPOSITORY=/mnt/d05-backup/repository RESTIC_PASSWORD_FILE=/var/lib/d05-fixture-password restic snapshots --json | jq -r '.[-1].id' > /var/lib/d05-snapshot-id")
    machine.succeed("python3 ${driver} init")
    machine.succeed(
      "install -m 600 ${keys.snakeOilEd25519PrivateKey} /tmp/d05-fixture-key",
      "for interface in /sys/class/net/*; do name=$(basename \"$interface\"); if test \"$name\" != lo; then ${pkgs.iproute2}/bin/ip link set dev \"$name\" down; fi; done",
      "test -z \"$(${pkgs.iproute2}/bin/ip route show default)\"",
    )
    machine.fail("${pkgs.coreutils}/bin/timeout 3 ${pkgs.bash}/bin/bash -c 'exec 3<>/dev/tcp/192.0.2.1/443'")
    machine.succeed("touch /tmp/d05-network-down", "python3 ${driver} offline")
    machine.succeed(
      "insta-nix-first-boot-status --state-dir /var/lib/d05-fixture | jq -e '.liveVerification == \"not-run\" and .tasks.acceptance.status != \"complete\"'",
      "ssh -i /tmp/d05-fixture-key -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR fixture@127.0.0.1 'test \"$(id -u)\" = 1500 && id -un > /home/fixture/d05-offline-login && printf offline-command-ok > /home/fixture/d05-offline-command'",
      "grep -qx fixture /home/fixture/d05-offline-login",
      "grep -qx offline-command-ok /home/fixture/d05-offline-command",
      "test -z \"$(${pkgs.iproute2}/bin/ip route show default)\"",
      "insta-nix-first-boot-status --state-dir /var/lib/d05-fixture | jq -e '.tasks.acceptance.status != \"complete\"'",
    )
    machine.succeed(
      "for interface in /sys/class/net/*; do name=$(basename \"$interface\"); if test \"$name\" != lo; then ${pkgs.iproute2}/bin/ip link set dev \"$name\" up; fi; done",
      "${pkgs.coreutils}/bin/timeout 60 ${pkgs.bash}/bin/bash -c 'until ${pkgs.iproute2}/bin/ip route show default | grep -q .; do sleep 1; done'",
    )
    machine.succeed("rm /tmp/d05-network-down", "python3 ${driver} check")
    machine.reboot()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("python3 ${driver} check")
  '';
}
