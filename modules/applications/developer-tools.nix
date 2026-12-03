{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkIf
    mkOption
    optionals
    types
    ;

  cfg = config.instaNix.developerTools;

  mkScript = import ../../lib/mk-script.nix {
    inherit pkgs lib;
    defaultDir = ./assets;
  };

  reconciler = mkScript {
    name = "developer-tools-reconcile";
    file = "developer-tools-reconcile.sh";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gawk
      gnugrep
      jq
      util-linux
    ];
    vars = {
      defaultManifestPath = cfg.manifestPath;
      defaultMaxAttempts = cfg.maxAttempts;
      defaultBackoffSeconds = cfg.backoffSeconds;
    };
  };

  # External tools are user-owned. The manifest only accepts structured
  # package manager records; it can never carry a shell command.
  toolName = types.strMatching "^[a-z0-9][a-z0-9._-]*$";
  packageName = types.strMatching "^(@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$";
  exactVersion = types.strMatching "^[0-9][0-9A-Za-z.+_-]*$";

  tool = types.submodule {
    options = {
      name = mkOption {
        type = toolName;
        description = "Stable command name exposed under the user prefix bin directory.";
        example = "ruff";
      };

      manager = mkOption {
        type = types.enum [
          "uv"
          "npm"
        ];
        description = "Package manager used for this tool. Only these structured managers are supported.";
      };

      package = mkOption {
        type = packageName;
        description = "Upstream package identifier. Exactly one source/version must be verified before enabling.";
        example = "ruff";
      };

      version = mkOption {
        type = exactVersion;
        description = "Exact upstream version. Ranges, tags, and unpinned specs are rejected.";
        example = "0.6.9";
      };

      runtime = mkOption {
        type = types.enum [
          "none"
          "nix"
        ];
        default = "none";
        description = ''
          Wrap only this tool's install with the repository's scoped
          with-nix-runtime helper. Keep "none" unless the tool is verified to
          require the Nix runtime libraries.
        '';
      };

      enable = mkOption {
        type = types.bool;
        default = false;
        description = "Whether this tool is part of the approved, reconciled set.";
      };
    };
  };

  inherit (cfg) tools;

  duplicateNames = lib.unique (
    lib.filter (name: (lib.count (candidate: candidate.name == name) tools) > 1) (
      map (entry: entry.name) tools
    )
  );

  invalidUvPackages = map (entry: entry.name) (
    lib.filter (entry: entry.manager == "uv" && lib.hasInfix "/" entry.package) tools
  );

  invalidNpmPackages = map (entry: entry.name) (
    lib.filter (
      entry:
      entry.manager == "npm" && lib.hasPrefix "@" entry.package && !(lib.hasInfix "/" entry.package)
    ) tools
  );

  manifest = {
    schema = 1;
    tools = map (entry: {
      inherit (entry)
        name
        manager
        package
        version
        runtime
        enable
        ;
    }) tools;
  };

  hasTools = lib.any (entry: entry.enable) tools;
in
{
  options.instaNix.developerTools = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable the developer-tools manifest and reconciler command.";
    };

    manifestPath = mkOption {
      type = types.str;
      default = "/etc/insta-nix/developer-tools/manifest.json";
      description = "Path to the Nix-generated developer-tools manifest.";
    };

    maxAttempts = mkOption {
      type = types.ints.positive;
      default = 3;
      description = "Bounded attempts per network install operation.";
    };

    backoffSeconds = mkOption {
      type = types.ints.unsigned;
      default = 5;
      description = "Initial retry delay in seconds; doubled up to 60 seconds.";
    };

    tools = mkOption {
      type = types.listOf tool;
      default = [ ];
      description = ''
        Approved external tools not already provided by Nix. Empty until O08
        owner selection. Disabled records document candidates without
        installation.
      '';
    };

    manifest = mkOption {
      type = types.attrsOf types.anything;
      readOnly = true;
      default = manifest;
      description = "Machine-readable developer-tools inventory.";
    };

    package = mkOption {
      type = types.package;
      readOnly = true;
      default = reconciler;
      description = "The developer-tools-reconcile command.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = duplicateNames == [ ];
        message = ''
          instaNix.developerTools.tools contains duplicate names:
          ${lib.concatStringsSep ", " duplicateNames}
        '';
      }
      {
        assertion = invalidUvPackages == [ ];
        message = ''
          uv tools must use Python package names, not paths:
          ${lib.concatStringsSep ", " invalidUvPackages}
        '';
      }
      {
        assertion = invalidNpmPackages == [ ];
        message = ''
          scoped npm packages must use the @scope/name form:
          ${lib.concatStringsSep ", " invalidNpmPackages}
        '';
      }
    ];

    # The manifest is build-time configuration only. It never installs a tool
    # and never reads credentials or package manager tokens.
    environment.etc."insta-nix/developer-tools/manifest.json".text = builtins.toJSON manifest;

    environment.systemPackages = [ reconciler ];

    # The timer runs only after at least one approved tool exists, so an empty
    # manifest leaves no periodic network activity.
    home-manager.users.${config.primaryUser.username}.imports = optionals hasTools [
      ./developer-tools-home.nix
    ];
  };
}
