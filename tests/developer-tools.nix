{
  lib,
  pkgs,
  laptopConfig,
  laptopBaseConfig,
  minimalConfig,
  modulePath,
}:
let
  module = import modulePath;

  # Bare module evaluation needs only the options this module touches.
  harness = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
      environment = {
        etc = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
        systemPackages = lib.mkOption {
          type = lib.types.listOf lib.types.anything;
          default = [ ];
        };
      };
      primaryUser.username = lib.mkOption {
        type = lib.types.str;
        default = "will";
      };
      home-manager.users = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
    };
  };

  evaluate =
    tools:
    lib.evalModules {
      modules = [
        module
        harness
        { instaNix.developerTools.tools = tools; }
      ];
    };

  defaultConfig = (evaluate [ ]).config;

  duplicate = [
    {
      name = "ruff";
      manager = "uv";
      package = "ruff";
      version = "0.6.9";
    }
    {
      name = "ruff";
      manager = "uv";
      package = "ruff";
      version = "0.6.9";
    }
  ];
  invalidManager = [
    {
      name = "unsafe";
      manager = "shell";
      package = "unsafe";
      version = "1.0.0";
    }
  ];
  invalidVersion = [
    {
      name = "ruff";
      manager = "uv";
      package = "ruff";
      version = "latest";
    }
  ];
  invalidUvPackage = [
    {
      name = "unsafe";
      manager = "uv";
      package = "../unsafe";
      version = "1.0.0";
    }
  ];
  invalidNpmPackage = [
    {
      name = "unsafe";
      manager = "npm";
      package = "@scope";
      version = "1.0.0";
    }
  ];
  disabled = [
    {
      name = "codex-lb";
      manager = "uv";
      package = "codex-lb";
      version = "0.0.0";
      enable = false;
    }
  ];

  duplicateResult = builtins.tryEval (
    lib.all (entry: entry.assertion) (evaluate duplicate).config.assertions
  );
  invalidManagerResult = builtins.tryEval (
    builtins.deepSeq (evaluate invalidManager).config.instaNix.developerTools.manifest true
  );
  invalidVersionResult = builtins.tryEval (
    builtins.deepSeq (evaluate invalidVersion).config.instaNix.developerTools.manifest true
  );
  invalidUvPackageResult = builtins.tryEval (
    builtins.deepSeq (evaluate invalidUvPackage).config.instaNix.developerTools.manifest true
  );
  invalidNpmPackageResult = builtins.tryEval (
    builtins.deepSeq (evaluate invalidNpmPackage).config.instaNix.developerTools.manifest true
  );

  duplicateRejected = !(duplicateResult.success && duplicateResult.value);
  invalidManagerRejected = !(invalidManagerResult.success && invalidManagerResult.value);
  invalidVersionRejected = !(invalidVersionResult.success && invalidVersionResult.value);
  invalidUvPackageRejected = !(invalidUvPackageResult.success && invalidUvPackageResult.value);
  invalidNpmPackageRejected = !(invalidNpmPackageResult.success && invalidNpmPackageResult.value);

  defaultManifest = defaultConfig.instaNix.developerTools.manifest;
  disabledManifest = (evaluate disabled).config.instaNix.developerTools.manifest;

  productionTools = laptopConfig.instaNix.developerTools.tools;
  productionManifest = laptopConfig.instaNix.developerTools.manifest;
  productionManifestFile = pkgs.writeText "developer-tools-manifest.json" (
    builtins.toJSON productionManifest
  );

  productionHasService = laptopConfig.systemd.user.services ? developer-tools-reconcile;
  productionHasTimer = laptopConfig.systemd.user.timers ? developer-tools-reconcile;
  productionHasPackage = builtins.any (
    package: (package.name or "") == "developer-tools-reconcile"
  ) laptopConfig.environment.systemPackages;

  recoveryHasModule = laptopBaseConfig ? instaNix && laptopBaseConfig.instaNix ? developerTools;
  minimalHasModule = minimalConfig ? instaNix && minimalConfig.instaNix ? developerTools;
in
assert lib.assertMsg (
  defaultManifest.tools == [ ]
) "developer-tools manifest must be empty until O08";
assert lib.assertMsg (
  defaultConfig.instaNix.developerTools.manifestPath == "/etc/insta-nix/developer-tools/manifest.json"
) "developer-tools manifest path is not the documented path";
assert lib.assertMsg duplicateRejected "duplicate developer-tool names must be rejected";
assert lib.assertMsg invalidManagerRejected "unsupported developer-tool managers must be rejected";
assert lib.assertMsg invalidVersionRejected "non-exact developer-tool versions must be rejected";
assert lib.assertMsg invalidUvPackageRejected "uv tools must not accept path-like packages";
assert lib.assertMsg invalidNpmPackageRejected "scoped npm tools must use @scope/name";
assert lib.assertMsg (
  builtins.length disabledManifest.tools == 1
  && (builtins.head disabledManifest.tools).enable == false
  && (builtins.head disabledManifest.tools).runtime == "none"
) "disabled records must remain documented but not enabled";
assert lib.assertMsg (
  productionTools == [ ]
) "production developer-tools list must remain empty until O08";
assert lib.assertMsg (
  productionManifest.tools == [ ]
) "production developer-tools manifest must remain empty until O08";
assert lib.assertMsg productionHasPackage "the reconciler must be exposed as a system package";
assert lib.assertMsg (
  !productionHasService
) "an empty developer-tools manifest must not import the user service";
assert lib.assertMsg (
  !productionHasTimer
) "an empty developer-tools manifest must not import the user timer";
assert lib.assertMsg (
  !recoveryHasModule
) "recovery configuration must not import the workstation developer-tools module";
assert lib.assertMsg (
  !minimalHasModule
) "minimal configuration must not import the workstation developer-tools module";
pkgs.runCommand "check-developer-tools-manifest"
  {
    inherit productionManifestFile;
    nativeBuildInputs = [ pkgs.jq ];
  }
  ''
    set -euo pipefail

    jq -e '.schema == 1 and (.tools | type == "array") and (.tools | length == 0)' \
      "$productionManifestFile" >/dev/null

    touch $out
  ''
