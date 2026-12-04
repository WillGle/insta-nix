{ lib, pkgs, ... }:
let
  setup =
    extra:
    lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ../modules/system/first-boot.nix
        {
          system.stateVersion = "26.05";
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "/dev/vda1";
            fsType = "ext4";
          };
        }
        extra
      ];
    };
  disabled = setup { };
  enabled = setup {
    instaNix.firstBoot = {
      enable = true;
      expectedBaseSystem = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-fixture";
    };
  };
  invalid = setup { instaNix.firstBoot.enable = true; };
  invalidTransition = setup {
    instaNix.firstBoot = {
      enable = true;
      expectedBaseSystem = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-fixture";
      transitionConfig = "/etc/insta-nix/transition.json";
    };
  };
  missingSecrets = setup {
    instaNix.firstBoot = {
      enable = true;
      verifySecrets = true;
      expectedBaseSystem = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-fixture";
    };
  };
  enrolledSecrets = setup {
    instaNix.firstBoot = {
      enable = true;
      verifySecrets = true;
      expectedBaseSystem = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-fixture";
      secretsManifest = "/etc/insta-nix/secrets/manifest.json";
      secretsChecker = pkgs.writeShellScriptBin "secret-check" "exit 1";
    };
  };
  allPass = system: lib.all (assertion: assertion.assertion) system.config.assertions;
in
assert lib.assertMsg (
  !(disabled.config.systemd.services ? insta-nix-first-boot-base)
) "first boot must default off";
assert lib.assertMsg (allPass enabled) "explicit base closure should evaluate";
assert lib.assertMsg (!(allPass invalid)) "missing base closure must fail";
assert lib.assertMsg (
  !(allPass invalidTransition)
) "transition configuration must have an approved digest";
assert lib.assertMsg (
  !(allPass missingSecrets)
) "secret verification must require explicit enrollment";
assert lib.assertMsg (allPass enrolledSecrets) "explicit secret metadata checker should evaluate";
assert lib.assertMsg (
  enabled.config.systemd.services.insta-nix-first-boot-base.serviceConfig.StateDirectoryMode == "0700"
) "first-boot state must be private";
assert lib.assertMsg (
  enabled.config.systemd.services.insta-nix-first-boot-base.wantedBy == [ ]
  &&
    enabled.config.systemd.services.insta-nix-first-boot-base.serviceConfig.TimeoutStartSec == "35min"
) "first-boot checks must not hold multi-user boot and must allow signed release verification";
assert lib.assertMsg (
  enabled.config.systemd.timers.insta-nix-first-boot-base.timerConfig.OnUnitInactiveSec == "1h"
) "base checks must be retryable without a rapid restart loop";
assert lib.assertMsg (
  enrolledSecrets.config.systemd.timers.insta-nix-first-boot-secrets.timerConfig.OnUnitInactiveSec
  == "1h"
) "secret checks must be retryable";
pkgs.runCommand "check-first-boot-module" { } ''
  touch "$out"
''
