{
  lib,
  pkgs,
  laptopConfig,
  laptopBaseConfig,
  minimalConfig,
  modulePath,
  sopsModule,
}:
let
  module = import modulePath;

  # Typed-option tests only need the options they exercise. The real module
  # test below uses the complete NixOS module tree and the pinned backend.
  harness = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
    };
  };

  evaluate =
    secrets:
    lib.evalModules {
      modules = [
        module
        harness
        { instaNix.secrets.secrets = secrets; }
      ];
    };

  syntheticSopsFile = pkgs.writeText "synthetic-secrets.yaml" ''
    # Synthetic encrypted-format fixture. It contains no real credential.
    synthetic: ENC[AES256_GCM,data:fixture-only,type:str]
  '';

  setup =
    extra:
    lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        sopsModule
        ../modules/system/secrets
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
      specialArgs = {
        inputs = {
          sops-nix.nixosModules.sops = sopsModule;
        };
      };
    };

  synthetic = setup {
    instaNix.secrets = {
      enable = true;
      validateSopsFiles = false;
      defaultSopsFile = syntheticSopsFile;
      secrets = {
        restic = {
          path = "/run/secrets/restic";
          purpose = "restic-password";
          application = "restic";
          owner = "root";
          group = "root";
          mode = "0400";
          restartUnits = [ "restic-backup.service" ];
        };
        optional-api = {
          path = "/run/secrets/optional-api";
          purpose = "api-token";
          application = "api-client";
          required = false;
          mode = "0440";
          group = "users";
        };
      };
    };
  };

  passwordWired = setup {
    users.users.alice = {
      isNormalUser = true;
    };
    instaNix.secrets = {
      enable = true;
      validateSopsFiles = false;
      defaultSopsFile = syntheticSopsFile;
      passwordHash = {
        user = "alice";
        secret = "alice-password";
        wire = true;
      };
      secrets.alice-password = {
        path = "/run/secrets-for-users/alice-password";
        purpose = "password-hash";
        application = "local-login";
      };
    };
  };

  passwordUnwired = setup {
    users.users.alice = {
      isNormalUser = true;
    };
    instaNix.secrets = {
      enable = true;
      validateSopsFiles = false;
      defaultSopsFile = syntheticSopsFile;
      passwordHash = {
        user = "alice";
        secret = "alice-password";
      };
      secrets.alice-password = {
        path = "/run/secrets/alice-password";
        purpose = "password-hash";
        application = "local-login";
      };
    };
  };

  validSecret = {
    path = "/run/secrets/restic";
    purpose = "restic-password";
    application = "restic";
    sopsFile = syntheticSopsFile;
  };

  valid = {
    restic = validSecret;
  };
  duplicate = {
    one = validSecret;
    two = validSecret // {
      application = "other";
    };
  };
  invalidMode = {
    restic = validSecret // {
      mode = "0644";
    };
  };
  invalidPath = {
    restic = validSecret // {
      path = "/nix/store/secret";
    };
  };
  invalidPurpose = {
    restic = validSecret // {
      purpose = "plaintext";
    };
  };
  invalidOwner = {
    restic = validSecret // {
      owner = "bad owner";
    };
  };
  invalidApplication = {
    restic = validSecret // {
      application = "Bad App";
    };
  };

  assertionsPass = config: lib.all (entry: entry.assertion) config.assertions;
  assertionsRejected = secrets: !(assertionsPass (evaluate secrets).config);
  typeRejected =
    secrets:
    !(builtins.tryEval (builtins.deepSeq (evaluate secrets).config.instaNix.secrets.manifest true))
    .success;
  duplicateRejected = assertionsRejected duplicate;
  invalidModeRejected = typeRejected invalidMode;
  invalidPathRejected = typeRejected invalidPath;
  invalidPurposeRejected = typeRejected invalidPurpose;
  invalidOwnerRejected = typeRejected invalidOwner;
  invalidApplicationRejected = typeRejected invalidApplication;

  syntheticManifest = synthetic.config.instaNix.secrets.manifest;
  productionManifest = laptopConfig.instaNix.secrets.manifest;
  productionHasModule = laptopConfig ? instaNix && laptopConfig.instaNix ? secrets;
  recoveryHasModule = laptopBaseConfig ? instaNix && laptopBaseConfig.instaNix ? secrets;
  minimalHasModule = minimalConfig ? instaNix && minimalConfig.instaNix ? secrets;

  wiring = {
    inherit (synthetic.config.sops)
      useSystemdActivation
      validateSopsFiles
      ;
    ageKeyFile = synthetic.config.sops.age.keyFile;
    ageSshKeyPaths = synthetic.config.sops.age.sshKeyPaths;
    ageSshKeyFile = synthetic.config.sops.age.sshKeyFile;
    gnupgHome = synthetic.config.sops.gnupg.home;
    restartUnits = synthetic.config.sops.secrets.restic.restartUnits;
    resticPath = synthetic.config.sops.secrets.restic.path;
    resticMode = synthetic.config.sops.secrets.restic.mode;
    resticOwner = synthetic.config.sops.secrets.restic.owner;
    resticGroup = synthetic.config.sops.secrets.restic.group;
    optionalPath = synthetic.config.sops.secrets.optional-api.path;
    optionalMode = synthetic.config.sops.secrets.optional-api.mode;
    optionalGroup = synthetic.config.sops.secrets.optional-api.group;
    guardService = synthetic.config.systemd.services.sops-install-secrets.serviceConfig.ExecStart;
    passwordHashedPasswordFile = passwordWired.config.users.users.alice.hashedPasswordFile;
    passwordNeededForUsers = passwordWired.config.sops.secrets.alice-password.neededForUsers;
    unwiredHasNoPasswordFile = passwordUnwired.config.users.users.alice.hashedPasswordFile == null;
  };

  manifestFile = pkgs.writeText "synthetic-secrets-manifest.json" (builtins.toJSON syntheticManifest);
  wiringFile = pkgs.writeText "synthetic-secrets-wiring.json" (builtins.toJSON wiring);
  productionManifestFile = pkgs.writeText "production-secrets-manifest.json" (
    builtins.toJSON productionManifest
  );
in
assert lib.assertMsg productionHasModule "the workstation must import the secrets module";
assert lib.assertMsg (
  !recoveryHasModule
) "recovery configuration must not import the workstation secrets module";
assert lib.assertMsg (
  !minimalHasModule
) "minimal configuration must not import the workstation secrets module";
assert lib.assertMsg (
  !laptopConfig.instaNix.secrets.enable
) "production secret enrollment must stay disabled until owner action";
assert lib.assertMsg (
  productionManifest.secrets == [ ]
) "production secret inventory must be empty until owner enrollment";
assert lib.assertMsg (
  productionManifest.bootstrap.ageKeyFile == "/var/lib/sops-nix/key.txt"
) "production age bootstrap key path must stay outside the store and Vault";
assert lib.assertMsg duplicateRejected "duplicate runtime secret paths must be rejected";
assert lib.assertMsg invalidModeRejected
  "group-writable or world-readable secret modes must be rejected";
assert lib.assertMsg invalidPathRejected "secret paths in the Nix store must be rejected";
assert lib.assertMsg invalidPurposeRejected "unknown secret purposes must be rejected";
assert lib.assertMsg invalidOwnerRejected "invalid account names must be rejected";
assert lib.assertMsg invalidApplicationRejected "invalid application names must be rejected";
assert lib.assertMsg (
  (builtins.length (evaluate valid).config.instaNix.secrets.manifest.secrets) == 1
) "valid synthetic secret declarations must produce a manifest";
assert lib.assertMsg (
  syntheticManifest.secrets != [ ] && (builtins.length syntheticManifest.secrets) == 2
) "the synthetic backend configuration must contain both declared secrets";
assert lib.assertMsg (
  wiring.ageKeyFile == "/var/lib/sops-nix/key.txt"
) "sops-nix age key path must match the typed option";
assert lib.assertMsg (wiring.ageSshKeyPaths == [ ]) "sops must not fall back to SSH host keys";
assert lib.assertMsg (wiring.ageSshKeyFile == null) "sops must not use an SSH age key file";
assert lib.assertMsg (wiring.gnupgHome == null) "sops must not use a GPG identity";
assert lib.assertMsg wiring.useSystemdActivation "sops must use systemd activation";
assert lib.assertMsg (
  !wiring.validateSopsFiles
) "the synthetic fixture must disable evaluation-time decryption";
assert lib.assertMsg (
  wiring.resticPath == "/run/secrets/restic"
) "sops secret path must be preserved";
assert lib.assertMsg (wiring.resticMode == "0400") "sops secret mode must be preserved";
assert lib.assertMsg (wiring.resticOwner == "root") "sops secret owner must be preserved";
assert lib.assertMsg (wiring.resticGroup == "root") "sops secret group must be preserved";
assert lib.assertMsg (
  wiring.optionalMode == "0440"
) "group-readable secret modes must be supported";
assert lib.assertMsg (wiring.optionalGroup == "users") "sops secret group must be preserved";
assert lib.assertMsg (
  wiring.restartUnits == [ "restic-backup.service" ]
) "sops restart units must be preserved";
assert lib.assertMsg (lib.hasInfix "sops-install-guard" wiring.guardService)
  "the sops service must be wrapped by the boot-safe guard";
assert lib.assertMsg (lib.hasInfix "--key-file /var/lib/sops-nix/key.txt" wiring.guardService)
  "the guard must receive the bootstrap key path";
assert lib.assertMsg (lib.hasInfix "--sops-install" wiring.guardService)
  "the guard must call the pinned sops installer";
assert lib.assertMsg (
  wiring.passwordHashedPasswordFile == "/run/secrets-for-users/alice-password"
) "a wired password hash must set hashedPasswordFile";
assert lib.assertMsg wiring.passwordNeededForUsers
  "a wired password hash must be provisioned before users are created";
assert lib.assertMsg wiring.unwiredHasNoPasswordFile
  "an unwired password hash must not change the existing login";
pkgs.runCommand "check-secrets" { } ''
  set -euo pipefail
  ${pkgs.jq}/bin/jq -e '
    .schema == 1
    and .backend == "sops-nix"
    and .bootstrap.ageKeyFile == "/var/lib/sops-nix/key.txt"
    and (.secrets | length) == 0
  ' ${productionManifestFile} >/dev/null
  ${pkgs.jq}/bin/jq -e '
    .schema == 1
    and .backend == "sops-nix"
    and (.secrets | length) == 2
    and ([.secrets[].name] | sort) == ["optional-api", "restic"]
    and ([.secrets[].purpose] | sort) == ["api-token", "restic-password"]
  ' ${manifestFile} >/dev/null
  ${pkgs.jq}/bin/jq -e '
    .ageKeyFile == "/var/lib/sops-nix/key.txt"
    and .ageSshKeyPaths == []
    and .gnupgHome == null
    and .useSystemdActivation == true
    and .validateSopsFiles == false
    and .passwordHashedPasswordFile == "/run/secrets-for-users/alice-password"
    and .passwordNeededForUsers == true
    and .unwiredHasNoPasswordFile == true
    and (.guardService | type) == "string"
  ' ${wiringFile} >/dev/null
  if grep -R -Fq -- 'REDACTED_SYNTHETIC_MARKER' ${manifestFile} ${wiringFile} ${productionManifestFile}; then
    echo "synthetic marker leaked into generated metadata" >&2
    exit 1
  fi
  touch $out
''
