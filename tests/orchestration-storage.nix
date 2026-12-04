{ pkgs, ... }:
let
  rootUuid = "5f1e333a-4722-4363-a5ff-ec6848001bca";
  espUuid = "A014-2D38";
  vaultUuid = "7931cd56-985d-4dd3-a3aa-4064e26a8d02";
  drive = serial: {
    size = 1024;
    driveConfig.deviceExtraOpts.serial = serial;
  };
  node = serials: {
    virtualisation = {
      useBootLoader = true;
      useEFIBoot = true;
      emptyDiskImages = map drive (serials ++ [ "duplicate-test" ]);
    };
    boot.loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    environment.systemPackages = with pkgs; [
      python3
      dosfstools
      e2fsprogs
      util-linux
      jq
    ];
    system.extraDependencies = [ ../install ];
  };
in
{
  name = "orchestration-storage";
  globalTimeout = 360;
  nodes = {
    systemFirst = node [
      "os-test"
      "vault-test"
    ];
    vaultFirst = node [
      "vault-test"
      "os-test"
    ];
  };
  testScript = ''
    import json
    import textwrap

    target = "/dev/disk/by-id/virtio-os-test"
    vault = "/dev/disk/by-id/virtio-vault-test"
    root_uuid = "${rootUuid}"
    esp_uuid = "${espUuid}"
    vault_uuid = "${vaultUuid}"
    disk_paths = []

    for machine in (systemFirst, vaultFirst):
        machine.start()
        machine.succeed("udevadm settle")
        disk = machine.succeed(f"readlink -f {target}").strip()
        disk_paths.append(disk)
        # Use a disposable real block device and a simulated root mount source
        # to exercise the current-Live-media ancestry rejection itself.
        machine.succeed("mkdir /tmp/mock-live-root", f"""cat > /tmp/mock-live-root/findmnt <<'SH'
    #!/bin/sh
    case "$*" in
      *'--mountpoint /') printf '%s\\n' '{disk}' ;;
      *) exec /run/current-system/sw/bin/findmnt "$@" ;;
    esac
    SH
    chmod +x /tmp/mock-live-root/findmnt""")
        status, output = machine.execute(
            f"PATH=/tmp/mock-live-root:$PATH bash ${../install}/inventory.sh check-live-ancestry {target} 2>&1"
        )
        assert status != 0 and "target is current Live media" in output, (status, output)
        # These destructive commands operate only on the explicitly named,
        # disposable virtual disks created by this NixOS test.
        machine.succeed(
            f"mkfs.ext4 -F -U {vault_uuid} {vault}",
            "mkdir -p /mnt/test-vault",
            f"mount {vault} /mnt/test-vault",
            "printf 'vault sentinel\\n' > /mnt/test-vault/sentinel",
            "umount /mnt/test-vault",
            f"printf 'label: gpt\\nsize=512MiB,type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B\\ntype=0FC63DAF-8483-4772-8E79-3D69D8477DE4\\n' | sfdisk {target}",
            "udevadm settle",
            f"mkfs.fat -F 32 -i A0142D38 {target}-part1",
            f"mkfs.ext4 -F -U {root_uuid} {target}-part2",
            "udevadm settle",
        )
        # Exercise the actual lsblk format and the production pure layout
        # checker, rather than assuming mocked JSON matches util-linux.
        layout = json.loads(machine.succeed(
            f"lsblk --json --paths --tree --output PATH,TYPE,PARTN,FSTYPE,UUID,PARTTYPE,PTTYPE -- {disk}"
        ))
        fixture = json.dumps(layout)
        script = textwrap.dedent(f"""
    import json, sys
    sys.path.insert(0, "${../install}")
    import orchestration_checks as checks
    layout = json.loads({fixture!r})
    identity = {{"rootFsUuid": "{root_uuid}", "espFatVolumeUuid": "{esp_uuid}"}}
    expected = checks.validate_partition_layout(layout, "{disk}", identity)
    assert expected["root"] != expected["esp"]
    layout["blockdevices"][0]["children"][1]["uuid"] = "bad"
    try:
        checks.validate_partition_layout(layout, "{disk}", identity)
    except checks.CheckError:
        pass
    else:
        raise AssertionError("wrong filesystem UUID was accepted")
    """)
        machine.succeed("cat > /tmp/check-layout.py <<'PY'\n" + script + "\nPY\npython3 /tmp/check-layout.py")
        machine.succeed(f"mount {vault} /mnt/test-vault", "grep -Fx 'vault sentinel' /mnt/test-vault/sentinel", "umount /mnt/test-vault", "rmdir /mnt/test-vault")
        # Exercise the full prepared-device check before any mounts. This
        # includes by-id/serial checks, duplicate UUID checks, and the Vault.
        prepared_check = textwrap.dedent(f"""
    import json, os, sys
    from types import SimpleNamespace
    from unittest import mock
    sys.path.insert(0, "${../install}")
    import orchestration_checks as checks
    import orchestration_state as journal
    import orchestrate
    identity = {{"schemaVersion": 1, "hostId": "fixture", "profile": "laptop-base",
                 "architecture": "x86_64-linux", "osWholeDiskById": "{target}",
                 "osSerial": "os-test", "rootFsUuid": "{root_uuid}",
                 "espFatVolumeUuid": "{esp_uuid}", "vaultPhysicalById": "{vault}",
                 "vaultSerial": "vault-test", "vaultFsUuid": "{vault_uuid}"}}
    inventory = {{"schemaVersion": 1, "identity": identity,
                  "inventory": {{"schemaVersion": 1, "rootFs": {{"device": "/dev/disk/by-uuid/{root_uuid}"}},
                                 "esp": {{"device": "/dev/disk/by-uuid/{esp_uuid}"}},
                                 "vault": {{"fsType": "ext4"}}}}}}
    with open("/tmp/inventory.json", "w") as handle:
        json.dump(inventory, handle)
    binding = {{"releaseSha": "a" * 40, "stableTag": "stable-fixture",
                "manifestSha256": "b" * 64, "inventorySha256": "c" * 64,
                "diskById": "{target}", "diskSerial": "os-test", "profile": "laptop-base",
                "backupApproval": "fixture", "sshHost": "fixture-host", "sshUser": "operator",
                "sshPort": 2222, "knownHostsSha256": "d" * 64, "remoteBundle": "/var/lib/release",
                "reconnectTimeout": 300, "trustAnchorSha256": "e" * 64, "signerIdentity": "fixture"}}
    result = checks.verify_prepared(binding, identity, "/tmp/inventory.json", "${../install}/inventory.sh")
    assert result["root"] != result["esp"]
    # Simulate a crash after formatting. Release verification is mocked here;
    # the journal and all prepared-disk/Vault checks are the production code.
    os.mkdir("/tmp/d04-state", 0o700)
    args = SimpleNamespace(release_sha=binding["releaseSha"], stable_tag=binding["stableTag"],
        manifest_sha256=binding["manifestSha256"], inventory_sha256=binding["inventorySha256"],
        disk_by_id=binding["diskById"], disk_serial=binding["diskSerial"],
        backup_approval=binding["backupApproval"], ssh_host=binding["sshHost"],
        ssh_user=binding["sshUser"], ssh_port=binding["sshPort"], known_hosts_sha256=binding["knownHostsSha256"],
        remote_bundle=binding["remoteBundle"], reconnect_timeout=binding["reconnectTimeout"],
        trust_anchor_sha256=binding["trustAnchorSha256"], signer_identity=binding["signerIdentity"],
        bundle="/tmp", journal_dir="/tmp/d04-state")
    current = journal.new_state(binding)
    with journal.locked_directory(args.journal_dir) as fd:
        journal.write_state(fd, current)
        for phase in ("plan", "release", "preflight", "authorization"):
            if current["phase"] != phase:
                current = orchestrate.step(fd, current, phase, "started")
            current = orchestrate.step(fd, current, phase, "complete")
        approval = {{"operationId": current["operationId"], "diskSerial": binding["diskSerial"],
                     "manifestSha256": binding["manifestSha256"]}}
        current = orchestrate.step(fd, current, "prepare", "started", approval=approval)
        current = orchestrate.step(fd, current, "prepare", "failed")
    with mock.patch.object(orchestrate, "verify_inputs", return_value=identity), \
         mock.patch.object(orchestrate, "INVENTORY", "${../install}/inventory.sh"):
        recovered = orchestrate.reconcile_preparation(args)
    assert (recovered["phase"], recovered["result"]) == ("prepare", "complete")
    """)
        machine.succeed("cat > /tmp/check-prepared.py <<'PY'\n" + prepared_check + "\nPY\npython3 /tmp/check-prepared.py")
        # An unavailable swap/mount inspection is not evidence that the
        # protected Vault is safe. Override only that read-only lsblk query.
        machine.succeed("mkdir /tmp/lsblk-failure", """cat > /tmp/lsblk-failure/lsblk <<'SH'
    #!/bin/sh
    case "$*" in *MOUNTPOINTS*) exit 1 ;; esac
    exec /run/current-system/sw/bin/lsblk "$@"
    SH
    chmod +x /tmp/lsblk-failure/lsblk""")
        status, output = machine.execute(
            "PATH=/tmp/lsblk-failure:$PATH bash ${../install}/inventory.sh verify-vault /tmp/inventory.json 2>&1"
        )
        assert status != 0 and "cannot inspect protected Vault mounts" in output, (status, output)
        # Identity mismatch and an already mounted target must fail closed.
        # Keep both the binding and fixture identity consistent so the first
        # case reaches the real disk-serial check rather than a local mismatch.
        wrong_serial = prepared_check.replace('"os-test"', '"wrong-serial"').replace('"/tmp/inventory.json"', '"/tmp/wrong-inventory.json"')
        status, output = machine.execute("cat > /tmp/check-wrong-serial.py <<'PY'\n" + wrong_serial + "\nPY\npython3 /tmp/check-wrong-serial.py 2>&1")
        assert status != 0 and "disk serial does not match" in output, (status, output)
        # Continue the reconciled operation through the actual mount phase.
        # Only release verification is injected; mount, journal and physical
        # safety checks execute unmodified inside the disposable guest.
        mount_phase = textwrap.dedent("""
    import json, sys
    from types import SimpleNamespace
    from unittest import mock
    sys.path.insert(0, "${../install}")
    import orchestrate
    with open("/tmp/inventory.json") as handle:
        identity = json.load(handle)["identity"]
    with open("/tmp/d04-state/journal.json") as handle:
        binding = json.load(handle)["binding"]
    args = SimpleNamespace(release_sha=binding["releaseSha"], stable_tag=binding["stableTag"],
        manifest_sha256=binding["manifestSha256"], inventory_sha256=binding["inventorySha256"],
        disk_by_id=binding["diskById"], disk_serial=binding["diskSerial"],
        backup_approval=binding["backupApproval"], ssh_host=binding["sshHost"],
        ssh_user=binding["sshUser"], ssh_port=binding["sshPort"], known_hosts_sha256=binding["knownHostsSha256"],
        remote_bundle=binding["remoteBundle"], reconnect_timeout=binding["reconnectTimeout"],
        trust_anchor_sha256=binding["trustAnchorSha256"], signer_identity=binding["signerIdentity"],
        bundle="/tmp", journal_dir="/tmp/d04-state")
    with mock.patch.object(orchestrate, "verify_inputs", return_value=identity), \
         mock.patch.object(orchestrate, "INVENTORY", "${../install}/inventory.sh"):
        result = orchestrate.mount_prepared(args)
    assert (result["phase"], result["result"]) == ("mount", "complete")
    """)
        machine.succeed("cat > /tmp/mount-phase.py <<'PY'\n" + mount_phase + "\nPY\npython3 /tmp/mount-phase.py")
        machine.succeed("mkdir /mnt/extra")
        status, output = machine.execute("python3 /tmp/check-prepared.py 2>&1")
        assert status != 0 and "mounted or used as swap" in output, (status, output)
        mount_check = textwrap.dedent(f"""
    import json, os, subprocess, sys
    sys.path.insert(0, "${../install}")
    import orchestration_checks as checks
    paths = {{"/mnt": "{target}-part2", "/mnt/boot": "{target}-part1", "/mnt/vault": "{vault}"}}
    expected = {{name: f"{{os.major(os.stat(path).st_rdev)}}:{{os.minor(os.stat(path).st_rdev)}}"
                for name, path in paths.items()}}
    snapshot = json.loads(subprocess.check_output([
        "findmnt", "--json", "--list", "--submounts", "--mountpoint", "/mnt",
        "--output", "TARGET,MAJ:MIN,FSROOT"]))
    checks.validate_mount_snapshot(snapshot, expected)
    identity = {{"schemaVersion": 1, "hostId": "fixture", "profile": "laptop-base",
                 "architecture": "x86_64-linux", "osWholeDiskById": "{target}",
                 "osSerial": "os-test", "rootFsUuid": "{root_uuid}",
                 "espFatVolumeUuid": "{esp_uuid}", "vaultPhysicalById": "{vault}",
                 "vaultSerial": "vault-test", "vaultFsUuid": "{vault_uuid}"}}
    inventory = {{"schemaVersion": 1, "identity": identity,
                  "inventory": {{"schemaVersion": 1, "vault": {{"fsType": "ext4"}}}}}}
    with open("/tmp/inventory.json", "w") as handle:
        json.dump(inventory, handle)
    binding = {{"releaseSha": "a" * 40, "stableTag": "stable-fixture",
                "manifestSha256": "b" * 64, "inventorySha256": "c" * 64,
                "diskById": "{target}", "diskSerial": "os-test", "profile": "laptop-base",
                "backupApproval": "fixture", "sshHost": "fixture-host", "sshUser": "operator",
                "sshPort": 2222, "knownHostsSha256": "d" * 64, "remoteBundle": "/var/lib/release",
                "reconnectTimeout": 300, "trustAnchorSha256": "e" * 64, "signerIdentity": "fixture"}}
    assert checks.verify_mounts(binding, identity, "/tmp/inventory.json", "${../install}/inventory.sh") == expected
    """)
        machine.succeed("cat > /tmp/check-mounts.py <<'PY'\n" + mount_check + "\nPY\npython3 /tmp/check-mounts.py")
        # A real extra mount must cause the same production validator to fail.
        machine.succeed("mount -t tmpfs tmpfs /mnt/extra")
        machine.fail("python3 /tmp/check-mounts.py")
        machine.succeed("umount /mnt/extra")
        # Duplicate a UUID on a third disposable disk. The production check
        # must reject ambiguity before treating an existing mount as safe.
        machine.succeed(f"mkfs.ext4 -F -U {root_uuid} /dev/disk/by-id/virtio-duplicate-test", "udevadm settle")
        status, output = machine.execute(
            f"bash ${../install}/inventory.sh check-mounted-disk {target} os-test {vault_uuid} /tmp/inventory.json 2>&1"
        )
        assert status != 0 and "duplicate filesystem UUIDs" in output, (status, output)
        machine.succeed("grep -Fx 'vault sentinel' /mnt/vault/sentinel",
                        "umount /mnt/vault", "umount /mnt/boot", "umount /mnt")
    assert disk_paths[0] != disk_paths[1], disk_paths
  '';
}
