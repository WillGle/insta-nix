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
  # The actual D03 recovery profile. It is mounted (not booted) here so the
  # install/verifier code used by this test is the bytes shipped on the ISO;
  # tests/recovery-iso-test.sh separately boots this profile in UEFI.
  recoveryIso =
    (pkgs.nixos {
      imports = [ ../profiles/recovery-iso.nix ];
    }).config.system.build.isoImage;
  makeRelease = pkgs.writeShellScript "make-real-install-release" ''
    set -euo pipefail
    mkdir -p /iso /mnt /run/release-stage
    iso="$(find ${recoveryIso} -type f -name '*.iso' -print -quit)"
    mount -o loop,ro "$iso" /iso
    mkfs.ext4 -F /dev/disk/by-id/virtio-staging-test
    mount /dev/disk/by-id/virtio-staging-test /run/release-stage
    repo=/run/builder-repo
    rm -rf "$repo"
    mkdir -p "$repo/install" "$repo/scripts"
    cp ${../install.sh} "$repo/install.sh"
    cp -R ${installer}/. "$repo/install/"
    cp ${../scripts/verify-release.sh} "$repo/scripts/verify-release.sh"
    cat > "$repo/flake.nix" <<'EOF'
    {
      outputs = { self }: {
        nixosConfigurations.laptop-base.config = {
          primaryUser.username = "operator";
          services.openssh.enable = true;
          users.users.operator.openssh.authorizedKeys.keys = [ "${keys.snakeOilEd25519PublicKey}" ];
          system.build.toplevel =
            builtins.appendContext "${target}" { "${target}".path = true; };
          instaNix.inventory = {
            schemaVersion = 1;
            schema = 1;
            hostId = "laptop";
            profile = "laptop";
            architecture = "x86_64-linux";
            os = {
              wholeDiskById = "/dev/disk/by-id/virtio-install-test";
              wholeDiskType = "virtio";
              serial = "install-test";
            };
            rootFsUuid = "${rootUuid}";
            rootFs = {
              device = "/dev/disk/by-uuid/${rootUuid}";
              uuid = "${rootUuid}";
              fsType = "ext4";
              mountPoint = "/";
              parentById = "/dev/disk/by-id/virtio-install-test-part2";
              readOnly = false;
              swap = false;
            };
            espFatVolumeUuid = "${bootUuid}";
            esp = {
              device = "/dev/disk/by-uuid/${bootUuid}";
              uuid = "${bootUuid}";
              fsType = "vfat";
              mountPoint = "/boot";
              parentById = "/dev/disk/by-id/virtio-install-test-part1";
              readOnly = false;
              swap = false;
            };
            vaultFsUuid = "${vaultUuid}";
            vault = {
              physicalById = "/dev/disk/by-id/virtio-vault-test";
              serial = "vault-test";
              wholeDiskType = "virtio";
              device = "/dev/disk/by-uuid/${vaultUuid}";
              uuid = "${vaultUuid}";
              fsType = "ext4";
              mountPoint = "/mnt/vault";
              parentById = "/dev/disk/by-id/virtio-vault-test";
              readOnly = false;
              swap = false;
            };
            controller = {
              publicKeyReference = "fixture";
              keyIncluded = false;
              productionEnrollmentRequired = true;
              approved = false;
            };
            networkBootstrap = {
              ethernetDhcp = true;
              separateWifiBootstrap = true;
              wifiBootstrapIncludesSecrets = false;
              unauthenticated = false;
              hostIdentityRequired = true;
              temporaryAuthorizedUser = "owner-approved-only";
              noAutoFormat = true;
              noAutoInstallOnBoot = true;
            };
            expectedFilesystems = [];
            noAutomaticDiskMutation = true;
            revalidateBeforeDiskMutation = true;
          };
        };
      };
    }
    EOF
    printf '%s\n' '{"nodes":{"root":{"inputs":{}}},"root":"root","version":7}' > "$repo/flake.lock"
    cd "$repo"
    git init --quiet
    git config user.name fixture
    git config user.email fixture@example.invalid
    git add flake.nix flake.lock install.sh install scripts
    git commit --quiet -m fixture
    revision="$(git rev-parse HEAD)"
    python3 - "$revision" <<'PY'
    import json
    import pathlib
    import sys
    sys.path.insert(0, "${installer}")
    import orchestration_checks as checks
    revision = sys.argv[1]
    report = {"schema": 1, "commit": revision, "overall": "pass",
              "architecture": "x86_64-linux", "profiles": ["laptop-base", "laptop"],
              "checks": [{"id": name, "required": True, "status": "pass"}
                         for name in sorted(checks.REQUIRED_CHECKS)]}
    pathlib.Path("/run/validation-report.json").write_text(json.dumps(report))
    PY
    INSTA_NIX_VALIDATION_REPORT=/run/validation-report.json \
    INSTA_NIX_RELEASE_SIGNING_KEY=/run/trust/release-key \
    INSTA_NIX_RELEASE_TAG=stable-fixture \
      bash install/prepare-release.sh "$revision" laptop-base /run/release-stage/bundle
    cd /run/release-stage/bundle
    sha256sum SHA256SUMS | cut -d' ' -f1 > digest
    jq '.identity' inventory.json > /run/trust/approved-identity.json
    cp /run/trust/allowed-signers /run/release-stage/fixture-allowed-signers
    cp /run/trust/approved-identity.json /run/release-stage/fixture-approved-identity.json
  '';
in
{
  name = if reverse then "orchestration-e2e-vault-first" else "orchestration-e2e-system-first";
  globalTimeout = 1500;
  nodes.machine = {
    boot.loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    boot.kernelModules = [ "loop" ];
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
      makeRelease
      recoveryIso
      target
      ../scripts/verify-release.sh
    ];
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.succeed(
        "udevadm settle",
        "mkdir -m 0700 /run/trust",
        "ssh-keygen -q -t ed25519 -N \"\" -f /run/trust/release-key",
        "printf 'fixture %s\\n' \"$(cat /run/trust/release-key.pub)\" > /run/trust/allowed-signers",
        "ssh-keygen -q -t ed25519 -N \"\" -f /run/trust/fixture-host-key",
        "mkdir -p /run/release-stage",
        "${makeRelease}",
        "printf '[127.0.0.1]:2222 %s\\n' \"$(cat /run/trust/fixture-host-key.pub)\" > /run/release-stage/bundle/known-hosts",
        "mkfs.ext4 -F -U ${vaultUuid} /dev/disk/by-id/virtio-vault-test",
        "mount /dev/disk/by-id/virtio-vault-test /mnt",
        "echo saved > /mnt/sentinel",
        "umount /mnt",
    )
    disk = "/dev/disk/by-id/virtio-install-test"
    # The controller's release verification, inventory checks and installer
    # all come from the mounted bytes of the actual D03 recovery ISO. The
    # fixture signing key and report are synthetic and generated at runtime.
    machine.succeed("""cat >/tmp/orchestration-fixture.py <<'PY'
    import errno, hashlib, json, os, subprocess, sys
    from types import SimpleNamespace
    from unittest import mock
    sys.path.insert(0, "${installer}")
    import orchestrate
    import orchestration_state as journal
    bundle = "/run/release-stage/bundle"
    with open(bundle + "/inventory.json", "rb") as handle:
        inventory_bytes = handle.read()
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
    with mock.patch.object(orchestrate, "VERIFIER", "/iso/scripts/verify-release.sh"), \\
         mock.patch.object(orchestrate, "INVENTORY", "/iso/install/inventory.sh"), \\
         mock.patch.object(orchestrate, "INSTALLER", "/iso/install/install-release.sh"):
      if sys.argv[1] == "prepare":
        os.mkdir(args.journal_dir, 0o700)
        assert orchestrate.preflight(args) == 1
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
        "cp /run/release-stage/bundle/{release,SHA256SUMS,digest,inventory.json} /mnt/etc/fixture-release/",
        "chmod 0644 /mnt/etc/fixture-release/*",
        "mkdir -p /mnt/etc/ssh",
        "install -m 0600 /run/trust/fixture-host-key /mnt/etc/ssh/ssh_host_ed25519_key",
        "install -m 0644 /run/trust/fixture-host-key.pub /mnt/etc/ssh/ssh_host_ed25519_key.pub",
        "git -C /mnt/etc/nixos rev-parse --is-inside-work-tree",
        rf"efibootmgr --create-only -d {disk} -p 1 -L InstaNixFixture -l '\EFI\BOOT\BOOTX64.EFI'",
        "efibootmgr --bootnext $(efibootmgr | grep InstaNixFixture | cut -c5-8)",
    )
    machine.reboot()
    print("HOSTNAME", machine.succeed("hostname"))
    print("BOOTED", machine.succeed("readlink -f /run/booted-system"))
    print("FAILED", machine.succeed("systemctl --failed --no-legend --plain || true"))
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
        "bash /etc/nixos/install/install-release.sh /etc/fixture-release $(cat /etc/fixture-release/digest) --verify",
    )
    machine.fail("timeout 20s ssh -n -i /run/fixture-ssh-key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -p 2222 root@127.0.0.1 true")
    # A booted system must match the approved whole-disk identity, not merely
    # have a filesystem with the expected UUID.
    status, output = machine.execute("bash /etc/nixos/install/inventory.sh check-booted-disk "
        + disk + " wrong-serial /run/release-stage/bundle/inventory.json 2>&1")
    assert status != 0 and "boot target differs from inventory" in output, (status, output)
    status, output = machine.execute("bash /etc/nixos/install/inventory.sh check-booted-disk "
        + "/dev/disk/by-id/virtio-vault-test vault-test /run/release-stage/bundle/inventory.json 2>&1")
    assert status != 0 and "boot target differs from inventory" in output, (status, output)
    # Keep the sidecar internally consistent while changing the expected Vault
    # serial. A matching filesystem UUID alone must not authorize handoff.
    machine.succeed("jq '.identity.vaultSerial = \"wrong-vault\" | .inventory.vault.serial = \"wrong-vault\"' "
        "/run/release-stage/bundle/inventory.json > /run/wrong-vault-inventory.json")
    status, output = machine.execute("bash /etc/nixos/install/inventory.sh check-booted-disk "
        + disk + " install-test /run/wrong-vault-inventory.json 2>&1")
    assert status != 0 and "protected Vault serial does not match" in output, (status, output)
    # Run the same installed-checkout verification as the approved operator
    # before exercising the controller's strict-SSH path.
    machine.succeed("timeout 20s ssh -n -i /run/fixture-ssh-key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -p 2222 operator@127.0.0.1 'bash /etc/nixos/install.sh /etc/fixture-release $(cat /etc/fixture-release/digest) --verify'")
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
    bundle = "/run/release-stage/bundle"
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
    # All controller checks run for real; after reboot the installed checkout
    # supplies the verifier/inventory/installer because the live ISO is gone.
    with mock.patch.object(orchestrate, "VERIFIER", "/etc/nixos/scripts/verify-release.sh"), \\
         mock.patch.object(orchestrate, "INVENTORY", "/etc/nixos/install/inventory.sh"), \\
         mock.patch.object(orchestrate, "INSTALLER", "/etc/nixos/install/install-release.sh"):
      final = orchestrate.verify_boot_after_reboot(args)
    assert (final["phase"], final["result"]) == ("handoff", "complete")
    PY
    eval "$(ssh-agent -s)" >/dev/null
    trap 'ssh-agent -k >/dev/null' EXIT
    ssh-add /run/fixture-ssh-key >/dev/null
    python3 /run/check-reconnect.py""")
  '';
}
