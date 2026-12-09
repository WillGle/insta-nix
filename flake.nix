{
  description = "Insta-Nix laptop and recovery profiles";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rofi-hub = {
      url = "github:WillGle/rofi-hub";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # O05 owner decision: sops-nix + age. Pinned to an immutable revision;
    # keep the nixpkgs input aligned with the host to avoid duplicate sets.
    sops-nix = {
      url = "github:Mic92/sops-nix/d5abe5e53200ad48254e8e6bd95e6cef94e66577";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      nixpkgs-unstable,
      home-manager,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      pkgs = nixpkgs.legacyPackages.${system};

      pkgsUnstable = import nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
        overlays = [
          (import ./pkgs/overlays.nix)
        ];
      };

      mkHomeModule = homeOverlay: { config, ... }: {
        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          backupFileExtension = "backup";
          users.${config.primaryUser.username}.imports = [ homeOverlay ];
          extraSpecialArgs = {
            inherit inputs;
            inherit pkgsUnstable;
          };
        };
      };

      mkHost =
        {
          hostModule,
          homeModule ? null,
        }:
        lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit inputs;
            inherit pkgsUnstable;
          };
          modules = [
            hostModule
          ]
          ++ lib.optionals (homeModule != null) [
            home-manager.nixosModules.home-manager
            (mkHomeModule homeModule)
          ];
        };

      hostConfigs = {
        laptop = mkHost {
          hostModule = ./hosts/laptop/default.nix;
          homeModule = ./modules/users/will/home.nix;
        };

        laptop-base = mkHost {
          hostModule = ./hosts/laptop/base.nix;
        };

        minimal = mkHost {
          hostModule = ./hosts/minimal/default.nix;
        };

        # Stage 2 of the standard install: the full desktop/user profile on the
        # machine that hosts/minimal already installed.
        will = mkHost {
          hostModule = ./hosts/will/default.nix;
          homeModule = ./modules/users/will/home.nix;
        };

        # D03 custom recovery ISO (pinned official NixOS ISO modules).
        # Build: nix build .#nixosConfigurations.recovery-iso.config.system.build.isoImage
        recovery-iso = mkHost {
          hostModule = ./hosts/recovery-iso.nix;
        };
      };

      homeCleanupBin =
        hostConfigs.laptop.config.home-manager.users.${hostConfigs.laptop.config.primaryUser.username}.home.file.".local/bin/home-cleanup".source;

      checks = {
        formatting =
          pkgs.runCommand "check-nixfmt"
            {
              nativeBuildInputs = [
                pkgs.findutils
                pkgs.nixfmt
              ];
            }
            ''
              find ${./.} -type f -name '*.nix' -print0 | xargs -0 nixfmt --check
              touch $out
            '';

        statix =
          pkgs.runCommand "check-statix"
            {
              nativeBuildInputs = [ pkgs.statix ];
            }
            ''
              statix check ${./.}
              touch $out
            '';

        deadnix =
          pkgs.runCommand "check-deadnix"
            {
              nativeBuildInputs = [ pkgs.deadnix ];
            }
            ''
              deadnix --fail ${./.}
              touch $out
            '';

        flatpak-inventory = import ./tests/flatpak-inventory.nix {
          inherit lib pkgs;
          laptopConfig = hostConfigs.laptop.config;
          laptopBaseConfig = hostConfigs.laptop-base.config;
          minimalConfig = hostConfigs.minimal.config;
          modulePath = ./modules/applications/flatpak.nix;
        };

        flatpak-reconcile = import ./tests/flatpak-reconcile.nix {
          inherit pkgs;
          reconciler = hostConfigs.laptop.config.instaNix.flatpak.reconcile.package;
          manifest = hostConfigs.laptop.config.instaNix.flatpak.manifest;
        };

        developer-tools-manifest = import ./tests/developer-tools.nix {
          inherit lib pkgs;
          laptopConfig = hostConfigs.laptop.config;
          laptopBaseConfig = hostConfigs.laptop-base.config;
          minimalConfig = hostConfigs.minimal.config;
          modulePath = ./modules/applications/developer-tools.nix;
        };

        developer-tools-reconcile = import ./tests/developer-tools-reconcile.nix {
          inherit pkgs;
          reconciler = hostConfigs.laptop.config.instaNix.developerTools.package;
          manifest = hostConfigs.laptop.config.instaNix.developerTools.manifest;
        };

        llm-models = import ./tests/llm-models.nix {
          inherit lib pkgs;
          laptopConfig = hostConfigs.laptop.config;
          laptopBaseConfig = hostConfigs.laptop-base.config;
          minimalConfig = hostConfigs.minimal.config;
          modulePath = ./modules/system/llm/options.nix;
        };

        llm-pull-manifest = import ./tests/llm-pull-manifest.nix {
          inherit pkgs;
          llmPull = hostConfigs.laptop.config.instaNix.llm.pullPackage;
        };

        secrets = import ./tests/secrets.nix {
          inherit lib pkgs;
          laptopConfig = hostConfigs.laptop.config;
          laptopBaseConfig = hostConfigs.laptop-base.config;
          minimalConfig = hostConfigs.minimal.config;
          modulePath = ./modules/system/secrets/options.nix;
          sopsModule = inputs.sops-nix.nixosModules.sops;
        };

        secrets-runtime = import ./tests/secrets-runtime.nix {
          inherit pkgs;
          sopsInstall = hostConfigs.laptop.config.sops.package;
          secretsTools = hostConfigs.laptop.config.instaNix.secrets.package;
        };

        inventory = import ./tests/inventory.nix {
          inherit lib pkgs;
          laptopBaseConfig = hostConfigs.laptop-base.config;
        };

        first-boot = import ./tests/first-boot.nix { inherit lib pkgs; };

        update-candidate-fixtures =
          pkgs.runCommand "check-update-candidate-fixtures" { nativeBuildInputs = [ pkgs.python3 ]; }
            ''
              export PYTHONDONTWRITEBYTECODE=1
              cd ${./.}
              python3 -m unittest discover -s tests -p 'test_update_candidate.py'
              touch "$out"
            '';

        deployment-contract-fixtures =
          pkgs.runCommand "check-deployment-contract-fixtures" { nativeBuildInputs = [ pkgs.python3 ]; }
            ''
              export PYTHONDONTWRITEBYTECODE=1
              cd ${./.}
              python3 -m unittest discover -s tests -p 'test_deployment_*.py'
              python3 -m unittest discover -s tests -p 'test_known_good_root.py'
              touch "$out"
            '';

        first-boot-fixtures =
          pkgs.runCommand "check-first-boot-fixtures" { nativeBuildInputs = [ pkgs.python3 ]; }
            ''
              export PYTHONDONTWRITEBYTECODE=1
              cd ${./.}
              python3 -m unittest discover -s tests -p 'test_first_boot_*.py'
              touch "$out"
            '';

        orchestration-fixtures =
          pkgs.runCommand "check-orchestration-fixtures"
            {
              nativeBuildInputs = with pkgs; [
                python3
                openssh
                jq
                bash
                coreutils
                findutils
                gnugrep
                gawk
              ];
            }
            ''
              export PYTHONDONTWRITEBYTECODE=1
              cd ${./.}
              python3 -m unittest discover -s tests -p 'test_orchestration_*.py'
              touch "$out"
            '';

        backup = import ./tests/backup.nix {
          inherit lib pkgs;
          modulePath = ./modules/system/backup;
        };

        application-consistent-snapshots = import ./tests/application-snapshots.nix {
          inherit pkgs;
          appSnapshot = hostConfigs.laptop.config.instaNix.backup.appSnapshotPackage;
        };

        retention-and-restore-drills = import ./tests/retention-and-restore-drills.nix {
          inherit pkgs;
          dataSh = ./install/data.sh;
        };

        backup-runtime = import ./tests/backup-runtime.nix {
          inherit pkgs;
          instaNixData = hostConfigs.laptop.config.instaNix.backup.package;
        };

        shellcheck =
          pkgs.runCommand "check-shellcheck"
            {
              nativeBuildInputs = [
                pkgs.coreutils
                pkgs.findutils
                pkgs.gnugrep
                pkgs.shellcheck
              ];
              homeCleanup = homeCleanupBin;
            }
            ''
              # SC2034 is used for environment-style configuration in the bench
              # scripts; SC2209 is a style warning in existing benchmark code.
              # SC1090/SC1091 cover store-path sources injected by Nix.
              : > scripts.nul
              while IFS= read -r -d "" file; do
                if head -n 1 "$file" | grep -qE '^#!.*(bash|/sh)'; then
                  printf '%s\0' "$file" >> scripts.nul
                fi
              done < <(
                {
                  find ${./.}/modules -type f \( -path '*/assets/*' -o -path '*/lib/*' \) -print0
                  find ${./.}/modules/desktop/sway -type f -print0
                  find ${./.}/scripts/bench -type f -name '*.sh' -print0
                }
              )
              xargs -0 shellcheck -x -s bash -S warning -e SC1090,SC1091,SC2034,SC2209 < scripts.nul
              shellcheck -x -s bash -S warning -e SC1090,SC1091,SC2034,SC2209 \
                ${./install.sh} \
                ${./install/bootstrap-menu.sh} \
                ${./install/inventory.sh} \
                ${./install/preflight.sh} \
                ${./install/prepare-release.sh} \
                ${./install/install-release.sh} \
                ${./install/data.sh} \
                ${./install/provision-disk.sh} \
                ${./scripts/validate-release.sh} \
                ${./scripts/validate-fast.sh} \
                ${./scripts/create-update-pr.sh} \
                ${./scripts/prepare-update-candidate.sh} \
                ${./scripts/release-smoke.sh} \
                ${./scripts/doctor.sh} \
                "$homeCleanup"
              touch $out
            '';

        shell-tests =
          pkgs.runCommand "check-shell-tests"
            {
              nativeBuildInputs = with pkgs; [
                bats
                coreutils
                findutils
                gawk
                gnused
                git
                jq
                python3
                util-linux
              ];
              REPO_ROOT = "${./.}";
              HOME_CLEANUP_BIN = "${homeCleanupBin}";
              ATOMIC_NOTE_BIN = "${inputs.rofi-hub.packages.${system}.atomic-note}/bin/atomic-note";
            }
            ''
              export HOME=$(mktemp -d)
              bats ${./tests/shell}
              touch $out
            '';
      };
    in
    {
      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = with pkgs; [
          nixd
          nixfmt
          statix
          deadnix
          shellcheck
          python3
          hyperfine
          jq
          git
        ];
      };

      formatter.x86_64-linux = pkgs.nixfmt;

      packages.x86_64-linux = {
        inherit (pkgs) nixos-install-tools;
        recovery-test-qemu = pkgs.qemu;
        recovery-test-ovmf = pkgs.OVMF.fd;
        recovery-test-iso-tools = pkgs.buildEnv {
          name = "recovery-test-iso-tools";
          paths = [
            pkgs.xorriso
            pkgs.squashfsTools
          ];
        };
        remote-install-storage-test = pkgs.testers.runNixOSTest ./tests/remote-install-storage.nix;
        release-builder-vm = pkgs.testers.runNixOSTest ./tests/release-builder-vm.nix;
        first-boot-vm = pkgs.testers.runNixOSTest ./tests/first-boot-vm.nix;
        test-host-vm = pkgs.testers.runNixOSTest ./tests/test-host-vm.nix;
        monitor-vm = pkgs.testers.runNixOSTest (
          import ./tests/monitor-vm.nix { inherit pkgs home-manager; }
        );
        deployment-watchdog-vm = pkgs.testers.runNixOSTest ./tests/deployment-watchdog-vm.nix;
        known-good-gc-vm = pkgs.testers.runNixOSTest ./tests/known-good-gc-vm.nix;
        vault-directories-vm = pkgs.testers.runNixOSTest ./tests/vault-directories-vm.nix;
        deployment-rollback-vm = pkgs.testers.runNixOSTest ./tests/deployment-rollback-vm.nix;
        remote-install-e2e = pkgs.testers.runNixOSTest ./tests/remote-install-e2e.nix;
        orchestration-storage-test = pkgs.testers.runNixOSTest ./tests/orchestration-storage.nix;
        orchestration-e2e = pkgs.testers.runNixOSTest (import ./tests/orchestration-e2e.nix false);
        orchestration-e2e-vault-first = pkgs.testers.runNixOSTest (
          import ./tests/orchestration-e2e.nix true
        );
        lifecycle-e2e = import ./tests/lifecycle-e2e.nix {
          inherit pkgs;
          components = [
            (pkgs.testers.runNixOSTest ./tests/release-builder-vm.nix)
            (pkgs.testers.runNixOSTest ./tests/remote-install-e2e.nix)
            (pkgs.testers.runNixOSTest ./tests/remote-install-storage.nix)
            (pkgs.testers.runNixOSTest (import ./tests/orchestration-e2e.nix false))
            (pkgs.testers.runNixOSTest (import ./tests/orchestration-e2e.nix true))
            (pkgs.testers.runNixOSTest ./tests/first-boot-vm.nix)
            (pkgs.testers.runNixOSTest ./tests/deployment-rollback-vm.nix)
            (pkgs.testers.runNixOSTest ./tests/deployment-watchdog-vm.nix)
            (pkgs.testers.runNixOSTest ./tests/known-good-gc-vm.nix)
            (pkgs.testers.runNixOSTest ./tests/vault-directories-vm.nix)
          ];
        };
      };

      checks.x86_64-linux = checks;

      nixosConfigurations = hostConfigs;
    };
}
