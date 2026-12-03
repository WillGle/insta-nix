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

  # Bare module evaluation needs the small set of options this module touches.
  harness = {
    options.assertions = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      default = [ ];
    };
    options.environment.etc = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = { };
    };
  };

  evaluate =
    apps:
    lib.evalModules {
      modules = [
        module
        harness
        { instaNix.flatpak.apps = apps; }
      ];
    };

  duplicate = [
    {
      id = "org.example.App";
      scope = "user";
    }
    {
      id = "org.example.App";
      scope = "user";
    }
  ];
  invalidId = [
    {
      id = "not a valid flatpak id";
      scope = "user";
    }
  ];
  unknownRemote = [
    {
      id = "org.example.App";
      scope = "user";
      remote = "unknown";
    }
  ];

  duplicateResult = builtins.tryEval (
    lib.all (entry: entry.assertion) (evaluate duplicate).config.assertions
  );
  invalidIdResult = builtins.tryEval (
    builtins.deepSeq (evaluate invalidId).config.instaNix.flatpak.manifest true
  );
  unknownRemoteResult = builtins.tryEval (
    lib.all (entry: entry.assertion) (evaluate unknownRemote).config.assertions
  );

  duplicateRejected = !(duplicateResult.success && duplicateResult.value);
  invalidIdRejected = !(invalidIdResult.success && invalidIdResult.value);
  unknownRemoteRejected = !(unknownRemoteResult.success && unknownRemoteResult.value);

  recoveryHasInventory = laptopBaseConfig ? instaNix && laptopBaseConfig.instaNix ? flatpak;
  minimalHasInventory = minimalConfig ? instaNix && minimalConfig.instaNix ? flatpak;

  manifest = laptopConfig.instaNix.flatpak.manifest;
  manifestFile = pkgs.writeText "flatpak-manifest.json" (builtins.toJSON manifest);
in
assert lib.assertMsg duplicateRejected "duplicate scope+id+branch Flatpak records must be rejected";
assert lib.assertMsg invalidIdRejected "invalid Flatpak IDs must be rejected";
assert lib.assertMsg unknownRemoteRejected "unknown Flatpak remotes must be rejected";
assert lib.assertMsg (
  !recoveryHasInventory
) "recovery configuration must not import the workstation Flatpak inventory";
assert lib.assertMsg (
  !minimalHasInventory
) "minimal configuration must not import the workstation Flatpak inventory";
pkgs.runCommand "check-flatpak-inventory"
  {
    inherit manifestFile;
    nativeBuildInputs = [ pkgs.jq ];
  }
  ''
    set -euo pipefail

    jq -e '.schema == 1' "$manifestFile" >/dev/null
    jq -e '.remotes.flathub.url == "https://dl.flathub.org/repo/flathub.flatpakrepo"' \
      "$manifestFile" >/dev/null

    test "$(jq '[.apps[] | select(.scope == "user" and .kind == "app" and .enable)] | length' "$manifestFile")" -eq 11
    test "$(jq '[.apps[] | select(.scope == "system" and .kind == "app" and .enable)] | length' "$manifestFile")" -eq 1
    test "$(jq '[.apps[] | select(.kind == "runtime")] | length' "$manifestFile")" -eq 4
    test "$(jq '[.apps[] | select(.kind == "runtime" and .enable)] | length' "$manifestFile")" -eq 0
    test "$(jq '[.apps[] | select(.commit != null)] | length' "$manifestFile")" -eq 0
    test "$(jq '[.apps[] | select(.remote != "flathub" or .branch != "stable")] | length' "$manifestFile")" -eq 0

    jq -e '
      [.apps[] | select(.kind == "runtime") | .id] | sort
      == [
        "org.kicad.KiCad.Library.Footprints",
        "org.kicad.KiCad.Library.Packages3D",
        "org.kicad.KiCad.Library.Symbols",
        "org.kicad.KiCad.Library.Templates"
      ]
    ' "$manifestFile" >/dev/null

    jq -e '[.apps[] | select(.id == "com.brave.Browser") | .scope] == ["user"]' \
      "$manifestFile" >/dev/null
    jq -e '[.apps[] | select(.id == "org.signal.Signal") | .scope] == ["system"]' \
      "$manifestFile" >/dev/null

    touch $out
  ''
