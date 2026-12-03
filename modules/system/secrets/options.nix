{
  config,
  lib,
  ...
}:
let
  inherit (lib)
    mkOption
    types
    ;

  cfg = config.instaNix.secrets;

  pathComponent = part: part != "" && part != "." && part != "..";
  isSafeAbsolutePath =
    path:
    path != "/"
    && lib.hasPrefix "/" path
    && lib.all pathComponent (lib.splitString "/" (lib.removePrefix "/" path));
  isRuntimePath = path: isSafeAbsolutePath path && !(lib.hasPrefix "${builtins.storeDir}/" path);
  isRunPath = path: isSafeAbsolutePath path && lib.hasPrefix "/run/" path;

  runtimePath = types.addCheck types.str isRuntimePath;
  accountName = types.strMatching "^[A-Za-z_][A-Za-z0-9_.-]*$";
  secretName = types.strMatching "^[a-z][a-z0-9-]*$";
  applicationName = types.strMatching "^[a-z0-9][a-z0-9._-]*$";
  secretMode = types.addCheck types.str (mode: builtins.match "0[46][04]0" mode != null);
  sopsFormat = types.enum [
    "yaml"
    "json"
    "binary"
    "dotenv"
    "ini"
  ];
  secretPurpose = types.enum [
    "password-hash"
    "restic-password"
    "restic-remote"
    "wifi"
    "vpn"
    "api-token"
    "service-credential"
  ];

  secret = types.submodule {
    options = {
      path = mkOption {
        type = runtimePath;
        default = "/run/secrets/${config._module.args.name}";
        description = ''
          Absolute runtime path for the decrypted file. It must not be in the
          Nix store. The default is the sops-nix runtime secret path.
        '';
      };

      purpose = mkOption {
        type = secretPurpose;
        default = "service-credential";
        description = "Approved runtime credential category.";
      };

      application = mkOption {
        type = applicationName;
        description = "Explicitly managed application or operation that consumes this secret.";
      };

      required = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Whether a missing credential blocks the declared application.
          Optional credentials are reported but do not fail the check.
        '';
      };

      owner = mkOption {
        type = accountName;
        default = "root";
        description = "Runtime file owner.";
      };

      group = mkOption {
        type = accountName;
        default = "root";
        description = "Runtime file group.";
      };

      mode = mkOption {
        type = secretMode;
        default = "0400";
        description = ''
          Four-digit octal mode. Only owner read/write and optional group read
          are accepted; group/world write and other access are rejected.
        '';
      };

      sopsFile = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Encrypted sops file override; defaults to instaNix.secrets.defaultSopsFile.";
      };

      sopsKey = mkOption {
        type = types.nullOr (types.addCheck types.str (key: key != ""));
        default = null;
        description = "Key inside the sops file; defaults to the attribute name.";
      };

      format = mkOption {
        type = types.nullOr sopsFormat;
        default = null;
        description = "Sops file format override.";
      };

      restartUnits = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Systemd units to restart after this secret changes.";
      };
    };
  };

  passwordHash = types.submodule {
    options = {
      user = mkOption {
        type = accountName;
        description = "Local account whose password hash is provided at runtime.";
      };

      secret = mkOption {
        type = secretName;
        description = "Secret with purpose password-hash.";
      };

      wire = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Set users.users.<user>.hashedPasswordFile to the runtime secret.
          Disabled until the owner has enrolled the credential; enabling it
          without an enrolled file can block local password login.
        '';
      };
    };
  };

  duplicatePaths = lib.filter (
    path:
    (lib.count (candidate: candidate == path) (map (entry: entry.path) (lib.attrValues cfg.secrets)))
    > 1
  ) (lib.unique (map (entry: entry.path) (lib.attrValues cfg.secrets)));

  missingSopsFiles = lib.filter (
    name: cfg.secrets.${name}.sopsFile == null && cfg.defaultSopsFile == null
  ) (lib.attrNames cfg.secrets);

  passwordHashSecret =
    if cfg.passwordHash == null || !(lib.hasAttr cfg.passwordHash.secret cfg.secrets) then
      null
    else
      cfg.secrets.${cfg.passwordHash.secret};

  manifest = {
    schema = 1;
    backend = "sops-nix";
    bootstrap.ageKeyFile = cfg.ageKeyFile;
    inherit (cfg) statusPath;
    secrets = map (
      name:
      let
        entry = cfg.secrets.${name};
      in
      {
        inherit name;
        inherit (entry)
          path
          mode
          owner
          group
          purpose
          application
          required
          ;
      }
    ) (builtins.sort builtins.lessThan (lib.attrNames cfg.secrets));
  };
in
{
  options.instaNix.secrets = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Enable the sops-nix + age backend. Disabled until the owner enrolls an
        age identity and approves the secret inventory.
      '';
    };

    ageKeyFile = mkOption {
      type = runtimePath;
      default = "/var/lib/sops-nix/key.txt";
      description = ''
        Bootstrap age private key path. This file is never stored in the Nix
        store, repository, or public ISO. Keep it off the Vault.
      '';
    };

    defaultSopsFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Encrypted sops file used when a secret does not specify one.";
    };

    defaultSopsFormat = mkOption {
      type = sopsFormat;
      default = "yaml";
      description = "Default format for sops files.";
    };

    validateSopsFiles = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Validate encrypted sops file structure during evaluation. Disable only
        for synthetic fixtures; production should keep this enabled.
      '';
    };

    useSystemdActivation = mkOption {
      type = types.bool;
      default = true;
      description = "Install secrets from a systemd unit instead of a boot activation script.";
    };

    protectBoot = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Wrap the sops installation unit so a missing key or failed decryption
        records status without failing boot. Consumers must use secret-check
        to gate only their own operation.
      '';
    };

    manifestPath = mkOption {
      type = runtimePath;
      default = "/etc/insta-nix/secrets/manifest.json";
      description = "Nix-generated metadata manifest. It never contains secret values.";
    };

    statusPath = mkOption {
      type = types.addCheck types.str isRunPath;
      default = "/run/insta-nix/secrets/status.json";
      description = "Runtime provisioning status. It never contains secret values.";
    };

    passwordHash = mkOption {
      type = types.nullOr passwordHash;
      default = null;
      description = "Optional local-login password hash declaration.";
    };

    secrets = mkOption {
      type = types.attrsOf secret;
      default = { };
      description = ''
        Runtime credential declarations. Records contain paths and metadata,
        never plaintext values. Empty until owner enrollment.
      '';
    };

    manifest = mkOption {
      type = types.attrsOf types.anything;
      readOnly = true;
      default = manifest;
      description = "Machine-readable runtime credential metadata.";
    };

    package = mkOption {
      type = types.nullOr types.package;
      default = null;
      internal = true;
      description = "Runtime secrets tools, wired by the secrets module.";
    };
  };

  config = {
    assertions = [
      {
        assertion = duplicatePaths == [ ];
        message = ''
          instaNix.secrets.secrets contains duplicate runtime paths:
          ${lib.concatStringsSep ", " duplicatePaths}
        '';
      }
      {
        assertion = missingSopsFiles == [ ];
        message = ''
          instaNix.secrets.secrets has no encrypted sops file for:
          ${lib.concatStringsSep ", " missingSopsFiles}
        '';
      }
      {
        assertion =
          cfg.passwordHash == null
          || (passwordHashSecret != null && passwordHashSecret.purpose == "password-hash");
        message = ''
          instaNix.secrets.passwordHash must reference a declared secret with
          purpose password-hash.
        '';
      }
      {
        assertion = !(cfg.protectBoot && !cfg.useSystemdActivation);
        message = "instaNix.secrets.protectBoot requires useSystemdActivation = true";
      }
      {
        assertion = cfg.passwordHash == null || !cfg.passwordHash.wire || passwordHashSecret != null;
        message = "instaNix.secrets.passwordHash.wire requires a declared password-hash secret";
      }
    ];
  };
}
