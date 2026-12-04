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
        system.extraDependencies = [
          installer
          ../scripts/verify-release.sh
        ];
        documentation.enable = false;
        system.stateVersion = "25.11";
      }
    )).config.system.build.toplevel;
  makeFixture = pkgs.writeShellScript "release-builder-fixture" ''
    set -euo pipefail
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
    test -z "$(git status --porcelain)"
  '';
in
{
  name = "release-builder";
  globalTimeout = 900;
  nodes.machine = {
    virtualisation = {
      writableStore = true;
      writableStoreUseTmpfs = false;
      diskSize = 8192;
      memorySize = 4096;
      emptyDiskImages = [
        {
          size = 4096;
          driveConfig.deviceExtraOpts.serial = "install-test";
        }
        {
          size = 2048;
          driveConfig.deviceExtraOpts.serial = "staging-test";
        }
        {
          size = 256;
          driveConfig.deviceExtraOpts.serial = "vault-test";
        }
      ];
    };
    environment.systemPackages = with pkgs; [
      bash
      coreutils
      dosfstools
      e2fsprogs
      findutils
      git
      gawk
      gnugrep
      gnused
      jq
      nix
      nixos-install-tools
      openssh
      python3
      util-linux
    ];
    system.extraDependencies = [
      installer
      makeFixture
      target
      ../scripts/verify-release.sh
    ];
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("udevadm settle")
    machine.succeed(
        "mkfs.ext4 -F -U ${vaultUuid} /dev/disk/by-id/virtio-vault-test",
        "mkdir -p /mnt/vault",
        "mount /dev/disk/by-id/virtio-vault-test /mnt/vault",
        "printf 'vault sentinel\\n' > /mnt/vault/sentinel",
        "umount /mnt/vault",
        "mkfs.ext4 -F -L release-staging /dev/disk/by-id/virtio-staging-test",
        "mkdir -p /run/release-staging",
        "mount /dev/disk/by-id/virtio-staging-test /run/release-staging",
        "${makeFixture}",
        "mkdir -m 0700 /run/trust",
        "ssh-keygen -q -t ed25519 -N \"\" -f /run/trust/release-key",
        "printf 'fixture %s\\n' \"$(cat /run/trust/release-key.pub)\" > /run/trust/allowed-signers",
    )
    machine.succeed("""set -e
    cd /run/builder-repo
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
    INSTA_NIX_RELEASE_TAG=release-stable-fixture \
      bash install/prepare-release.sh "$revision" laptop-base /run/release-staging/bundle
    """)
    # The builder must have produced an authenticated, signed release whose
    # closure and source bytes match the clean fixture revision.
    machine.succeed("""set -e
    bundle=/run/release-staging/bundle
    test -f "$bundle/closure.nar" -a -f "$bundle/source.bundle"
    test -f "$bundle/release" -a -f "$bundle/inventory.json"
    test -f "$bundle/SHA256SUMS" -a -f "$bundle/SHA256SUMS.sig"
    test -f "$bundle/release.json" -a -f "$bundle/release.json.sig"
    test -f "$bundle/validation-report.json"
    cd "$bundle"
    sha256sum --check --strict SHA256SUMS
    manifest="$(sha256sum SHA256SUMS | cut -d' ' -f1)"
    bash /run/builder-repo/scripts/verify-release.sh --bundle "$bundle" --schema 1 \
      --signed --trust-anchor /run/trust/allowed-signers \
      --trust-anchor-sha256 "$(sha256sum /run/trust/allowed-signers | cut -d' ' -f1)" \
      --identity fixture --manifest-digest "$manifest" \
      --expected-sha "$(git -C /run/builder-repo rev-parse HEAD)" \
      --expected-tag release-stable-fixture --expected-profile laptop-base \
      --expected-architecture x86_64-linux
    bash /run/builder-repo/install/install-release.sh "$bundle" "$manifest" --check-bundle
    test "$(sed -n '3p' "$bundle/release")" = "${target}"
    nix-store --import < closure.nar >/dev/null
    nix-store --query --requisites "$(sed -n '3p' "$bundle/release")" >/dev/null
    git -C /run/builder-repo bundle verify "$bundle/source.bundle" >/dev/null
    test "$(git -C /run/builder-repo status --porcelain)" = ""
    """)
    # A dirty fixture revision must be refused before any new output appears.
    machine.succeed("touch /run/builder-repo/dirty")
    status, output = machine.execute(
        "cd /run/builder-repo && INSTA_NIX_RELEASE_SIGNING_KEY=/run/trust/release-key "
        "bash install/prepare-release.sh $(git rev-parse HEAD) laptop-base /run/release-staging/dirty 2>&1")
    assert status != 0 and "clean checkout" in output, (status, output)
    assert machine.execute("test -e /run/release-staging/dirty")[0] != 0
    machine.succeed("rm /run/builder-repo/dirty")
    # The Vault sentinel disk was never mounted or formatted by the builder.
    machine.succeed(
        "mount /dev/disk/by-id/virtio-vault-test /mnt/vault",
        "grep -Fx 'vault sentinel' /mnt/vault/sentinel",
        "umount /mnt/vault",
    )
  '';
}
