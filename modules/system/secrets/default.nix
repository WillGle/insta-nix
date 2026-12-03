{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.instaNix.secrets;

  mkSystemScript = import ../../../lib/mk-script.nix {
    inherit pkgs lib;
    defaultDir = ./assets;
  };

  secretCheck = mkSystemScript {
    name = "secret-check";
    file = "secret-check.sh";
    vars = {
      defaultManifestPath = cfg.manifestPath;
    };
    runtimeInputs = with pkgs; [
      coreutils
      jq
    ];
  };

  sopsGuard = mkSystemScript {
    name = "sops-install-guard";
    file = "sops-install-guard.sh";
    runtimeInputs = with pkgs; [
      coreutils
      jq
    ];
  };

  secretsTools = pkgs.symlinkJoin {
    name = "insta-nix-secrets-tools";
    paths = [
      secretCheck
      sopsGuard
    ];
  };

  manifestFile = pkgs.writeText "secrets-manifest.json" (builtins.toJSON cfg.manifest);

  passwordWireEnabled = cfg.enable && cfg.passwordHash != null && cfg.passwordHash.wire;

  etcPath = lib.removePrefix "/etc/" cfg.manifestPath;
in
{
  imports = [
    ./options.nix
    ./sops.nix
  ];

  config = {
    instaNix.secrets.package = secretsTools;

    environment.etc.${etcPath}.source = manifestFile;

    environment.systemPackages = [ secretsTools ];

    systemd.tmpfiles.rules = lib.mkIf cfg.enable [
      "d /var/lib/sops-nix 0700 root root -"
    ];

    users.users = lib.mkIf passwordWireEnabled {
      ${cfg.passwordHash.user}.hashedPasswordFile = cfg.secrets.${cfg.passwordHash.secret}.path;
    };

    assertions = [
      {
        assertion = lib.hasPrefix "/etc/" cfg.manifestPath;
        message = "instaNix.secrets.manifestPath must be below /etc/";
      }
      {
        assertion = !passwordWireEnabled || lib.hasAttr cfg.passwordHash.user config.users.users;
        message = ''
          instaNix.secrets.passwordHash.user does not exist:
          ${cfg.passwordHash.user}
        '';
      }
      {
        assertion =
          !passwordWireEnabled
          || lib.hasPrefix "/run/secrets-for-users/" cfg.secrets.${cfg.passwordHash.secret}.path;
        message = ''
          A wired password hash must use a path below /run/secrets-for-users/.
        '';
      }
    ];
  };
}
