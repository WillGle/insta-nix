{
  config,
  lib,
  inputs,
  ...
}:
let
  cfg = config.instaNix.secrets;

  passwordSecretName = if cfg.passwordHash == null then null else cfg.passwordHash.secret;

  sopsSecret = name: entry: {
    inherit (entry)
      path
      mode
      owner
      group
      restartUnits
      ;

    key = if entry.sopsKey == null then name else entry.sopsKey;
    format = if entry.format == null then cfg.defaultSopsFormat else entry.format;
    sopsFile = if entry.sopsFile == null then cfg.defaultSopsFile else entry.sopsFile;
    neededForUsers = passwordSecretName == name && cfg.passwordHash != null && cfg.passwordHash.wire;
  };

  configuredSecrets = lib.mapAttrs sopsSecret cfg.secrets;

  regularSecrets = lib.filterAttrs (_: entry: !entry.neededForUsers) configuredSecrets;

  guard = "${config.instaNix.secrets.package}/bin/sops-install-guard";
  install = "${config.sops.package}/bin/sops-install-secrets";
  sopsManifest = config.system.build.sops-nix-manifest;

  guardCommand =
    manifest:
    lib.escapeShellArgs [
      guard
      "--key-file"
      cfg.ageKeyFile
      "--manifest"
      (toString manifest)
      "--status"
      cfg.statusPath
      "--sops-install"
      install
    ];
in
{
  imports = [ inputs.sops-nix.nixosModules.sops ];

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          cfg.defaultSopsFile != null
          || cfg.secrets == { }
          || lib.all (entry: entry.sopsFile != null) (lib.attrValues cfg.secrets);
        message = ''
          instaNix.secrets requires defaultSopsFile or an explicit sopsFile for
          every declared secret.
        '';
      }
      {
        assertion =
          cfg.passwordHash == null
          || !cfg.passwordHash.wire
          || lib.hasPrefix "/run/secrets-for-users/" cfg.secrets.${cfg.passwordHash.secret}.path;
        message = ''
          A wired password hash must use a path below /run/secrets-for-users/.
          sops-nix provisions password hashes before users are created.
        '';
      }
    ];

    sops = {
      age = {
        keyFile = cfg.ageKeyFile;
        generateKey = false;

        # O05 is an age-only decision. Do not fall back to host SSH or GPG keys.
        sshKeyFile = lib.mkForce null;
        sshKeyCmd = lib.mkForce null;
        sshKeyPaths = lib.mkForce [ ];
      };

      gnupg = {
        home = lib.mkForce null;
        sshKeyPaths = lib.mkForce [ ];
      };

      inherit (cfg)
        useSystemdActivation
        validateSopsFiles
        defaultSopsFormat
        ;

      secrets = configuredSecrets;
    }
    // lib.optionalAttrs (cfg.defaultSopsFile != null) {
      inherit (cfg) defaultSopsFile;
    };

    systemd.services.sops-install-secrets = lib.mkIf (cfg.protectBoot && regularSecrets != { }) {
      serviceConfig.ExecStart = lib.mkForce (guardCommand sopsManifest);
    };
  };
}
