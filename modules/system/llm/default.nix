{
  config,
  pkgs,
  pkgsUnstable,
  lib,
  ...
}:
let
  llamaCppVulkan = pkgsUnstable.llama-cpp.override { vulkanSupport = true; };

  # Keep unstable RADV scoped to llama.cpp (see graphics.nix).
  # Use the same package set for llama.cpp and RADV to avoid mixed runtime ABIs;
  # reassess this wrapper when changing either package. Performance is unverified.
  radvUnstableIcd = "${pkgsUnstable.mesa}/share/vulkan/icd.d/radeon_icd.x86_64.json";

  llamaCppWrapped = pkgs.symlinkJoin {
    name = "llama-cpp-radv-26.2";
    paths = [ llamaCppVulkan ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    # Replace the ICD search path to exclude stable RADV on this single-GPU host.
    postBuild = ''
      for bin in "$out"/bin/*; do
        [ -f "$bin" ] || continue
        wrapProgram "$bin" --set VK_DRIVER_FILES "${radvUnstableIcd}"
      done
    '';
  };

  mkSystemScript = import ../../../lib/mk-script.nix {
    inherit pkgs lib;
    defaultDir = ./assets;
  };

  llmLib = ./assets/llm-common.sh;

  modelManifest = pkgs.writeText "llm-models.json" (builtins.toJSON config.instaNix.llm.manifest);

  llmPull = mkSystemScript {
    name = "llm-pull";
    vars = {
      vaultDevice = lib.escapeShellArg (config.fileSystems."/mnt/vault".device or "");
      defaultManifestPath = lib.escapeShellArg config.instaNix.llm.manifestPath;
      defaultModelRoot = lib.escapeShellArg config.instaNix.llm.modelRoot;
    };
    dir = ./assets;
    runtimeInputs = with pkgs; [
      coreutils
      curl
      findutils
      gawk
      gnugrep
      gnused
      util-linux
      jq
    ];
  };

  budget = config.instaNix.llm.memoryBudgetGiB;
  # Override detection: llmfit sees only 4 GiB VRAM and misses shared GTT.
  llmfitWrapped = pkgs.writeShellScriptBin "llmfit" ''
    exec ${pkgsUnstable.llmfit}/bin/llmfit ${
      lib.optionalString (budget != null) "--memory ${toString budget}G"
    } "$@"
  '';

  llmPackages = [
    llamaCppWrapped
    llmfitWrapped
    llmPull
    (mkSystemScript {
      name = "llm-fit";
      dir = ./assets;
      vars = {
        llmLib = "${llmLib}";
      };
      excludeShellChecks = [ "SC2034" ];
      runtimeInputs = with pkgs; [
        coreutils
        gawk
      ];
    })
    (mkSystemScript {
      name = "llm-list";
      dir = ./assets;
      runtimeInputs = with pkgs; [
        coreutils
        curl
        findutils
        gawk
        jq
        python3Packages.gguf
      ];
    })
  ];
in
{
  imports = [ ./options.nix ];
  config = {
    instaNix.llm.pullPackage = llmPull;
    environment.etc."insta-nix/llm/models.json".source = modelManifest;
    environment.systemPackages = llmPackages;
  };
}
