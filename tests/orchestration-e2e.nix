reverse:
{ pkgs, ... }:
let
  rootUuid = "5f1e333a-4722-4363-a5ff-ec6848001bca";
  bootUuid = "A014-2D38";
  vaultUuid = "e9d27e90-0cc0-4268-ab29-580dec2f3b85";
  keys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  installer = ../install;
  target =
    (pkgs.nixos (
      { modulesPath, ... }:
      {
        imports = [ (modulesPath + "/testing/test-instrumentation.nix") ];
        networking.hostName = "insta-nix-installed";
        boot = {
          initrd.availableKernelModules = [
            "virtio_pci"
            "virtio_blk"
          ];
          kernelParams = [ "console=ttyS0" ];
          loader = {
            systemd-boot.enable = true;
            efi.canTouchEfiVariables = true;
          };
        };
        fileSystems = {
          "/" = {
            device = "/dev/disk/by-uuid/${rootUuid}";
            fsType = "ext4";
          };
          "/boot" = {
            device = "/dev/disk/by-uuid/${bootUuid}";
            fsType = "vfat";
          };
          "/mnt/vault" = {
            device = "/dev/disk/by-uuid/${vaultUuid}";
            fsType = "ext4";
          };
        };
        services.openssh = {
          enable = true;
          ports = [ 2222 ];
          settings = {
            PermitRootLogin = "no";
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
            AllowUsers = [ "operator" ];
          };
        };
        users.users.operator = {
          isNormalUser = true;
          openssh.authorizedKeys.keys = [ keys.snakeOilEd25519PublicKey ];
        };
        environment.systemPackages = [
          pkgs.git
          pkgs.python3
          pkgs.jq
        ];
        environment.etc."fixture-ssh-key".source = keys.snakeOilEd25519PrivateKey;
        system.extraDependencies = [
          installer
          ../scripts/verify-release.sh
        ];
        documentation.enable = false;
        system.stateVersion = "25.11";
      }
    )).config.system.build.toplevel;
  isoMarker = pkgs.runCommand "fixture.iso" { nativeBuildInputs = [ pkgs.xorriso ]; } ''
    mkdir contents
    touch contents/fixture
    xorriso -as mkisofs -o "$out" contents
  '';
  makeFixture = pkgs.writeShellScript "make-remote-install-fixture" ''
        set -euo pipefail
        mkdir -p /run/release-stage /iso /mnt
        mkfs.ext4 -F /dev/disk/by-id/virtio-staging-test
        mount /dev/disk/by-id/virtio-staging-test /run/release-stage
        mount -o loop,ro "$1" /iso
        cd /run/release-stage
        git init --quiet source
        echo fixture > source/README
        cp ${../install.sh} source/install.sh
        cp -R ${installer} source/install
        git -C source add README
        git -C source add install.sh install
        git -C source -c user.name=fixture -c user.email=fixture@example.invalid commit --quiet -m fixture
        git -C source bundle create "$PWD/source.bundle" HEAD
        revision="$(git -C source rev-parse HEAD)"
        printf '%s\n' "$revision" laptop-base "${target}" \
          "/dev/disk/by-uuid/${rootUuid}" "/dev/disk/by-uuid/${bootUuid}" "/dev/disk/by-uuid/${vaultUuid}" > release
        cat > inventory.json <<'JSON'
    {
      "schemaVersion": 1,
      "kind": "insta-nix-inventory-sidecar",
      "inventory": {
        "schemaVersion": 1,
        "hostId": "laptop",
        "profile": "laptop",
        "architecture": "x86_64-linux",
        "os": { "wholeDiskById": "/dev/disk/by-id/virtio-install-test", "serial": "install-test" },
        "rootFsUuid": "${rootUuid}",
        "rootFs": { "device": "/dev/disk/by-uuid/${rootUuid}", "uuid": "${rootUuid}", "fsType": "ext4", "mountPoint": "/", "parentById": "/dev/disk/by-id/virtio-install-test-part2" },
        "espFatVolumeUuid": "${bootUuid}",
        "esp": { "device": "/dev/disk/by-uuid/${bootUuid}", "uuid": "${bootUuid}", "fsType": "vfat", "mountPoint": "/boot", "parentById": "/dev/disk/by-id/virtio-install-test-part1" },
        "vaultFsUuid": "${vaultUuid}",
        "vault": { "physicalById": "/dev/disk/by-id/virtio-vault-test", "serial": "vault-test", "device": "/dev/disk/by-uuid/${vaultUuid}", "uuid": "${vaultUuid}", "fsType": "ext4", "mountPoint": "/mnt/vault", "parentById": "/dev/disk/by-id/virtio-vault-test" },
        "controller": { "publicKeyReference": "tests/remote-install-e2e.nix", "keyIncluded": false },
        "networkBootstrap": { "ethernetDhcp": true, "separateWifiBootstrap": true, "wifiBootstrapIncludesSecrets": false, "unauthenticated": false, "hostIdentityRequired": true },
        "expectedFilesystems": [],
        "noAutomaticDiskMutation": true,
        "revalidateBeforeDiskMutation": true
      },
      "identity": {
        "schemaVersion": 1,
        "hostId": "laptop",
        "profile": "laptop",
        "architecture": "x86_64-linux",
        "osWholeDiskById": "/dev/disk/by-id/virtio-install-test",
        "osSerial": "install-test",
        "rootFsUuid": "${rootUuid}",
        "espFatVolumeUuid": "${bootUuid}",
        "vaultPhysicalById": "/dev/disk/by-id/virtio-vault-test",
        "vaultSerial": "vault-test",
        "vaultFsUuid": "${vaultUuid}"
      }
    }
    JSON
        closure="$(nix-store --query --requisites "${target}")"
        mapfile -t paths <<< "$closure"
        nix-store --export "''${paths[@]}" > closure.nar
        sha256sum closure.nar source.bundle release inventory.json > SHA256SUMS
        sha256sum SHA256SUMS | cut -d ' ' -f1 > digest
  '';
in
{
  name = if reverse then "orchestration-e2e-vault-first" else "orchestration-e2e-system-first";
  globalTimeout = 900;
  nodes.machine = {
    boot.loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    virtualisation = {
      useBootLoader = true;
      useEFIBoot = true;
      memorySize = 4096;
      additionalPaths = [ target ];
      emptyDiskImages =
        (
          if reverse then
            [
              {
                size = 256;
                driveConfig.deviceExtraOpts.serial = "vault-test";
              }
              {
                size = 4096;
                driveConfig.deviceExtraOpts.serial = "install-test";
              }
            ]
          else
            [
              {
                size = 4096;
                driveConfig.deviceExtraOpts.serial = "install-test";
              }
              {
                size = 256;
                driveConfig.deviceExtraOpts.serial = "vault-test";
              }
            ]
        )
        ++ [
          {
            size = 2048;
            driveConfig.deviceExtraOpts.serial = "staging-test";
          }
        ];
    };
    environment.systemPackages = with pkgs; [
      dosfstools
      e2fsprogs
      efibootmgr
      git
      jq
      nixos-install-tools
      python3
      openssh
    ];
    system.extraDependencies = [
      installer
      isoMarker
      makeFixture
      ../scripts/verify-release.sh
    ];
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.succeed(
        "udevadm settle",
        "${makeFixture} ${isoMarker}",
        "mkfs.ext4 -F -U ${vaultUuid} /dev/disk/by-id/virtio-vault-test",
        "mount /dev/disk/by-id/virtio-vault-test /mnt",
        "echo saved > /mnt/sentinel",
        "umount /mnt",
        "mkdir -m 0700 /run/trust",
        "ssh-keygen -q -t ed25519 -N \"\" -f /run/trust/fixture-host-key",
        "printf '[127.0.0.1]:2222 %s\\n' \"$(cat /run/trust/fixture-host-key.pub)\" > /run/release-stage/known-hosts",
    )
    # Synthetic signing keys are generated at runtime inside the disposable VM,
    # never embedded in the Nix store. The separate /run/trust copies model
    # externally pinned trust material; no production credentials are used.
    machine.succeed("""set -e
    ssh-keygen -q -t ed25519 -N \"\" -f /run/trust/release-key
    printf 'fixture %s\\n' \"$(cat /run/trust/release-key.pub)\" > /run/trust/allowed-signers
    jq '.identity' /run/release-stage/inventory.json > /run/trust/approved-identity.json
    cp /run/trust/allowed-signers /run/release-stage/fixture-allowed-signers
    cp /run/trust/approved-identity.json /run/release-stage/fixture-approved-identity.json
    cat >/run/make-signed-fixture.py <<'PY'
    import hashlib, json, pathlib, sys
    sys.path.insert(0, "${installer}")
    import orchestration_checks as checks
    bundle = pathlib.Path("/run/release-stage")
    lines = (bundle / "release").read_text().splitlines()
    inventory = json.loads((bundle / "inventory.json").read_text())
    report = {"schema": 1, "commit": lines[0], "overall": "pass", "architecture": "x86_64-linux",
      "profiles": ["laptop-base", "laptop"], "checks": [
        {"id": name, "required": True, "status": "pass"} for name in sorted(checks.REQUIRED_CHECKS)]}
    (bundle / "validation-report.json").write_text(json.dumps(report))
    artifacts = ("closure.nar", "source.bundle", "release", "inventory.json")
    metadata = {"schema": 1, "sourceRevision": lines[0], "commit": lines[0], "tag": "stable-fixture",
      "hostProfile": "laptop-base", "profile": "laptop-base", "architecture": "x86_64-linux",
      "systemStorePath": lines[2], "inventoryBinding": inventory["identity"],
      "manifestDigest": hashlib.sha256((bundle / "SHA256SUMS").read_bytes()).hexdigest(),
      "validationReport": report, "artifactSize": sum((bundle / name).stat().st_size for name in artifacts)}
    (bundle / "release.json").write_text(json.dumps(metadata))
    PY
    python3 /run/make-signed-fixture.py
    ssh-keygen -q -Y sign -f /run/trust/release-key -n insta-nix-release /run/release-stage/SHA256SUMS
    ssh-keygen -q -Y sign -f /run/trust/release-key -n insta-nix-release /run/release-stage/release.json""")
    disk = "/dev/disk/by-id/virtio-install-test"
    # Simulate an interrupted preparation, then use the real controller's
    # reconciliation, mount and installation functions. Signed release
    # validation uses synthetic runtime signing keys. The ISO marker and
    # release fixture remain synthetic, not evidence for real release building.
    machine.succeed("""cat >/tmp/orchestration-fixture.py <<'PY'
    import errno, hashlib, json, os, subprocess, sys
    from types import SimpleNamespace
    from unittest import mock
    sys.path.insert(0, "${installer}")
    import orchestrate
    import orchestration_state as journal
    bundle = "/run/release-stage"
    with open(bundle + "/inventory.json", "rb") as handle:
        inventory_bytes = handle.read()
    identity = json.loads(inventory_bytes)["identity"]
    revision = open(bundle + "/release").readline().strip()
    digest = open(bundle + "/digest").read().strip()
    binding = {"releaseSha": revision, "stableTag": "stable-fixture",
      "manifestSha256": digest, "inventorySha256": hashlib.sha256(inventory_bytes).hexdigest(),
      "diskById": "/dev/disk/by-id/virtio-install-test", "diskSerial": "install-test",
      "profile": "laptop-base", "backupApproval": "synthetic-fixture", "sshHost": "127.0.0.1",
      "sshUser": "operator", "sshPort": 2222,
      "knownHostsSha256": hashlib.sha256(open(bundle + "/known-hosts", "rb").read()).hexdigest(),
      "remoteBundle": "/etc/fixture-release", "reconnectTimeout": 300,
      "trustAnchorSha256": hashlib.sha256(open("/run/trust/allowed-signers", "rb").read()).hexdigest(),
      "signerIdentity": "fixture"}
    args = SimpleNamespace(release_sha=revision, stable_tag=binding["stableTag"],
      manifest_sha256=digest, inventory_sha256=binding["inventorySha256"],
      disk_by_id=binding["diskById"], disk_serial=binding["diskSerial"],
      backup_approval=binding["backupApproval"], ssh_host=binding["sshHost"],
      ssh_user=binding["sshUser"], ssh_port=binding["sshPort"], known_hosts_sha256=binding["knownHostsSha256"],
      remote_bundle=binding["remoteBundle"], reconnect_timeout=binding["reconnectTimeout"],
      trust_anchor_sha256=binding["trustAnchorSha256"], signer_identity=binding["signerIdentity"],
      bundle=bundle, journal_dir=bundle + "/journal", known_hosts=bundle + "/known-hosts",
      trust_anchor="/run/trust/allowed-signers", expected_inventory="/run/trust/approved-identity.json")
    with mock.patch.object(orchestrate, "VERIFIER", "${../scripts/verify-release.sh}"), \\
         mock.patch.object(orchestrate, "INVENTORY", "${installer}/inventory.sh"), \\
         mock.patch.object(orchestrate, "INSTALLER", "${installer}/install-release.sh"):
      if sys.argv[1] == "prepare":
        os.mkdir(args.journal_dir, 0o700)
        current = journal.new_state(binding)
        with journal.locked_directory(args.journal_dir) as fd:
          journal.write_state(fd, current)
          for phase in ("plan", "release", "preflight"):
            if current["phase"] != phase:
              current = orchestrate.step(fd, current, phase, "started")
            current = orchestrate.step(fd, current, phase, "complete")
        def approve(prompt):
          return prompt.removeprefix("Type ").removesuffix(" to approve this disk preparation: ")
        # Inject an interruption only after the real installer returned; its
        # separate serial confirmation is supplied via the guest's pipe.
        with mock.patch.object(sys.stdin, "isatty", return_value=True), \\
             mock.patch("builtins.input", side_effect=approve), \\
             mock.patch.object(orchestrate.checks, "verify_prepared", side_effect=orchestrate.checks.CheckError("synthetic interruption")):
          try:
            orchestrate.prepare_with_fresh_approval(args)
          except orchestrate.checks.CheckError as exc:
            assert str(exc) == "synthetic interruption"
          else:
            raise AssertionError("interruption was not reached")
      elif sys.argv[1] == "resume":
        current = orchestrate.reconcile_preparation(args)
        assert (current["phase"], current["result"]) == ("prepare", "complete")
        # Interrupt after root mounts, before mounting the ESP. A resumed
        # operation must inspect the existing root and mount only the remainder.
        real_run = subprocess.run
        def interrupt_esp(command, **kwargs):
          if command[0] == "mount" and command[-1] == "/mnt/boot":
            raise subprocess.CalledProcessError(1, command)
          return real_run(command, **kwargs)
        with mock.patch.object(orchestrate.subprocess, "run", side_effect=interrupt_esp):
          try:
            orchestrate.mount_prepared(args)
          except subprocess.CalledProcessError:
            pass
          else:
            raise AssertionError("mount interruption not reached")
        with open(args.journal_dir + "/journal.json") as handle:
          interrupted = json.load(handle)
        assert (interrupted["phase"], interrupted["result"]) == ("mount", "failed")
        current = orchestrate.resume_safe(args)
        assert (current["phase"], current["result"]) == ("mount", "complete")
        # Import the fixture closure, then interrupt before the installer can
        # finish. Resume must retry install-mounted without formatting.
        def interrupt_after_import(command, **kwargs):
          if "--install-mounted" in command:
            with open(bundle + "/closure.nar", "rb") as closure:
              real_run(["nix-store", "--store", "/mnt", "--import"], stdin=closure,
                       stdout=subprocess.DEVNULL, check=True, timeout=600)
            raise subprocess.CalledProcessError(1, command)
          return real_run(command, **kwargs)
        with mock.patch.object(orchestrate.subprocess, "run", side_effect=interrupt_after_import):
          try:
            orchestrate.install_with_verified_mounts(args)
          except subprocess.CalledProcessError:
            pass
          else:
            raise AssertionError("installation interruption not reached")
        with open(args.journal_dir + "/journal.json") as handle:
          interrupted = json.load(handle)
        assert (interrupted["phase"], interrupted["result"]) == ("install", "failed")
        def forbid_prepare(command, **kwargs):
          if "--prepare-disk" in command:
            raise AssertionError("resume attempted destructive preparation")
          return real_run(command, **kwargs)
        # Exhaust only this disposable VM's mounted target filesystem. A
        # failed retry must remain failed and must not invoke preparation.
        filler = "/mnt/d04-full-disk-fixture"
        fd = os.open(filler, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        try:
          offset = 0
          for chunk in (32 * 1024 * 1024, 1024 * 1024, 4096):
            while True:
              try:
                os.posix_fallocate(fd, offset, chunk)
                offset += chunk
              except OSError as exc:
                if exc.errno != errno.ENOSPC:
                  raise
                break
          assert os.statvfs("/mnt").f_bavail == 0
          with mock.patch.object(orchestrate.subprocess, "run", side_effect=forbid_prepare):
            try:
              orchestrate.resume_safe(args)
            except subprocess.CalledProcessError:
              pass
            else:
              raise AssertionError("installation succeeded on a full filesystem")
          with open(args.journal_dir + "/journal.json") as handle:
            full_disk = json.load(handle)
          assert (full_disk["phase"], full_disk["result"]) == ("install", "failed")
        finally:
          os.close(fd)
          os.unlink(filler)
        with mock.patch.object(orchestrate.subprocess, "run", side_effect=forbid_prepare):
          current = orchestrate.resume_safe(args)
        assert (current["phase"], current["result"]) == ("install", "complete")
      else:
        raise AssertionError("unknown fixture phase")
    PY
    printf 'ERASE install-test\\n' | python3 /tmp/orchestration-fixture.py prepare""")
    machine.succeed(f"mount {disk}-part2 /mnt", "printf 'prepared sentinel\\n' > /mnt/prepared-sentinel", "umount /mnt")
    partition_table_before = machine.succeed(f"sfdisk --dump {disk}")
    filesystems_before = machine.succeed(f"lsblk -nro PARTN,FSTYPE,UUID -- {disk}")
    machine.succeed("python3 /tmp/orchestration-fixture.py resume")
    assert machine.succeed(f"sfdisk --dump {disk}") == partition_table_before
    assert machine.succeed(f"lsblk -nro PARTN,FSTYPE,UUID -- {disk}") == filesystems_before
    machine.succeed("grep -Fx 'prepared sentinel' /mnt/prepared-sentinel")
    machine.succeed(
        "mkdir -p /mnt/etc/fixture-release",
        "cp /run/release-stage/{release,SHA256SUMS,digest,inventory.json} /mnt/etc/fixture-release/",
        "mkdir -p /mnt/etc/ssh",
        "install -m 0600 /run/trust/fixture-host-key /mnt/etc/ssh/ssh_host_ed25519_key",
        "install -m 0644 /run/trust/fixture-host-key.pub /mnt/etc/ssh/ssh_host_ed25519_key.pub",
        "git -C /mnt/etc/nixos rev-parse --is-inside-work-tree",
        rf"efibootmgr --create-only -d {disk} -p 1 -L InstaNixFixture -l '\EFI\BOOT\BOOTX64.EFI'",
        "efibootmgr --bootnext $(efibootmgr | grep InstaNixFixture | cut -c5-8)",
    )
    machine.reboot()
    machine.wait_for_unit("sshd.service")
    machine.succeed(
        "test $(hostname) = insta-nix-installed",
        "grep -Fx saved /mnt/vault/sentinel",
        "install -m 0600 /etc/fixture-ssh-key /run/fixture-ssh-key",
        "mkdir -p /run/release-stage",
        "mount /dev/disk/by-id/virtio-staging-test /run/release-stage",
        "mkdir -m 0700 /run/trust",
        "cp /run/release-stage/fixture-allowed-signers /run/trust/allowed-signers",
        "cp /run/release-stage/fixture-approved-identity.json /run/trust/approved-identity.json",
        "timeout 20s ssh -n -i /run/fixture-ssh-key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -p 2222 operator@127.0.0.1 true",
        "${pkgs.bash}/bin/bash ${installer}/install-release.sh /etc/fixture-release $(cat /etc/fixture-release/digest) --verify",
    )
    machine.fail("timeout 20s ssh -n -i /run/fixture-ssh-key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -p 2222 root@127.0.0.1 true")
    # A booted system must match the approved whole-disk identity, not merely
    # have a filesystem with the expected UUID.
    status, output = machine.execute("${pkgs.bash}/bin/bash ${installer}/inventory.sh check-booted-disk "
        + disk + " wrong-serial /run/release-stage/inventory.json 2>&1")
    assert status != 0 and "boot target differs from inventory" in output, (status, output)
    status, output = machine.execute("${pkgs.bash}/bin/bash ${installer}/inventory.sh check-booted-disk "
        + "/dev/disk/by-id/virtio-vault-test vault-test /run/release-stage/inventory.json 2>&1")
    assert status != 0 and "boot target differs from inventory" in output, (status, output)
    # Keep the sidecar internally consistent while changing the expected Vault
    # serial. A matching filesystem UUID alone must not authorize handoff.
    machine.succeed("jq '.identity.vaultSerial = \"wrong-vault\" | .inventory.vault.serial = \"wrong-vault\"' "
        "/run/release-stage/inventory.json > /run/wrong-vault-inventory.json")
    status, output = machine.execute("${pkgs.bash}/bin/bash ${installer}/inventory.sh check-booted-disk "
        + disk + " install-test /run/wrong-vault-inventory.json 2>&1")
    assert status != 0 and "protected Vault serial does not match" in output, (status, output)
    # Construct trust from the guest console's public host key, not from an
    # unauthenticated network scan. The alternate key is synthetic and proves
    # that a wrong pinned host identity is rejected.
    machine.succeed("""set -e
    printf '[127.0.0.1]:2222 %s\\n' "$(cat /etc/ssh/ssh_host_ed25519_key.pub)" > /run/known-hosts
    ssh-keygen -q -t ed25519 -N "" -f /run/wrong-host-key
    printf '[127.0.0.1]:2222 %s\\n' "$(cat /run/wrong-host-key.pub)" > /run/wrong-known-hosts
    cat >/run/check-reconnect.py <<'PY'
    import hashlib, json, pathlib, sys
    from types import SimpleNamespace
    from unittest import mock
    sys.path.insert(0, "${installer}")
    import orchestrate
    import orchestration_remote as remote
    digest = pathlib.Path("/etc/fixture-release/digest").read_text().strip()
    def run(path, disk_serial="install-test", inventory_sha256=None, release_sha=None):
      known_hosts = pathlib.Path(path)
      remote.reconnect_and_verify(host="127.0.0.1", user="operator", port=2222,
        remote_bundle="/etc/fixture-release", manifest_sha256=digest,
        inventory_sha256=inventory_sha256 or hashlib.sha256(pathlib.Path("/etc/fixture-release/inventory.json").read_bytes()).hexdigest(),
        disk_by_id="/dev/disk/by-id/virtio-install-test", disk_serial=disk_serial,
        release_sha=release_sha or pathlib.Path("/etc/fixture-release/release").read_text().splitlines()[0],
        known_hosts=str(known_hosts), known_hosts_sha256=hashlib.sha256(known_hosts.read_bytes()).hexdigest(),
        timeout=20)
    run("/run/known-hosts")
    for options in ({"disk_serial": "wrong-serial"}, {"inventory_sha256": "0" * 64},
                    {"release_sha": "0" * 40}):
      try:
        run("/run/known-hosts", **options)
      except remote.RemoteError:
        pass
      else:
        raise AssertionError("SSH accepted incorrect remote disk or inventory identity")
    pathlib.Path("/etc/nixos/unauthorized-fixture").write_text("dirty checkout")
    try:
      try:
        run("/run/known-hosts")
      except remote.RemoteError:
        pass
      else:
        raise AssertionError("SSH accepted a modified release checkout")
    finally:
      pathlib.Path("/etc/nixos/unauthorized-fixture").unlink()
    try:
      run("/run/wrong-known-hosts")
    except remote.RemoteError as exc:
      assert "identity" in str(exc), str(exc)
    else:
      raise AssertionError("wrong host key accepted")
    bundle = "/run/release-stage"
    with open(bundle + "/inventory.json") as handle:
      identity = json.load(handle)["identity"]
    with open(bundle + "/journal/journal.json") as handle:
      operation = json.load(handle)
    binding = operation["binding"]
    args = SimpleNamespace(release_sha=binding["releaseSha"], stable_tag=binding["stableTag"],
      manifest_sha256=binding["manifestSha256"], inventory_sha256=binding["inventorySha256"],
      disk_by_id=binding["diskById"], disk_serial=binding["diskSerial"],
      backup_approval=binding["backupApproval"], ssh_host=binding["sshHost"],
      ssh_user=binding["sshUser"], ssh_port=binding["sshPort"], known_hosts_sha256=binding["knownHostsSha256"],
      remote_bundle=binding["remoteBundle"], reconnect_timeout=binding["reconnectTimeout"],
      trust_anchor_sha256=binding["trustAnchorSha256"], signer_identity=binding["signerIdentity"],
      bundle=bundle, journal_dir=bundle + "/journal", known_hosts=bundle + "/known-hosts",
      confirm_rebooted=operation["operationId"], trust_anchor="/run/trust/allowed-signers",
      expected_inventory="/run/trust/approved-identity.json")
    # All controller checks run for real; only verifier/inventory script
    # locations are adapted to the NixOS test guest's immutable store paths.
    with mock.patch.object(orchestrate, "VERIFIER", "${../scripts/verify-release.sh}"), \\
         mock.patch.object(orchestrate, "INVENTORY", "${installer}/inventory.sh"):
      final = orchestrate.verify_boot_after_reboot(args)
    assert (final["phase"], final["result"]) == ("handoff", "complete")
    PY
    eval "$(ssh-agent -s)" >/dev/null
    trap 'ssh-agent -k >/dev/null' EXIT
    ssh-add /run/fixture-ssh-key >/dev/null
    python3 /run/check-reconnect.py""")
  '';
}
