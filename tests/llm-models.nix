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
    };
  };

  evaluate =
    models:
    lib.evalModules {
      modules = [
        module
        harness
        { instaNix.llm.models = models; }
      ];
    };

  defaultConfig = (evaluate [ ]).config;

  revision = "1111111111111111111111111111111111111111";
  sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

  model =
    overrides:
    {
      name = "tiny";
      repository = "fixture/tiny-GGUF";
      quantization = "Q4_K_M";
      destination = "/mnt/vault/lmstudio-models/tiny";
      files = [
        {
          path = "tiny.gguf";
          inherit sha256;
          size = 16;
        }
      ];
      inherit revision;
    }
    // overrides;

  valid = [ (model { }) ];

  duplicateNames = [
    (model { })
    (model {
      destination = "/mnt/vault/lmstudio-models/tiny-two";
    })
  ];
  duplicateDestinations = [
    (model { })
    (model {
      name = "tiny-two";
      files = [
        {
          path = "tiny-two.gguf";
          inherit sha256;
          size = 16;
        }
      ];
    })
  ];
  duplicateFiles = [
    (model {
      files = [
        {
          path = "tiny.gguf";
          inherit sha256;
          size = 16;
        }
        {
          path = "tiny.gguf";
          inherit sha256;
          size = 16;
        }
      ];
    })
  ];

  assertionsPass = cfg: lib.all (entry: entry.assertion) cfg.assertions;

  duplicateNamesRejected = !(assertionsPass (evaluate duplicateNames).config);
  duplicateDestinationsRejected = !(assertionsPass (evaluate duplicateDestinations).config);
  duplicateFilesRejected = !(assertionsPass (evaluate duplicateFiles).config);
  invalidEmptyFilesRejected = !(assertionsPass (evaluate invalidEmptyFiles).config);

  invalidRevision = [ (model { revision = "main"; }) ];
  invalidSha = [
    (model {
      files = [
        {
          path = "tiny.gguf";
          sha256 = "ABC";
          size = 16;
        }
      ];
    })
  ];
  invalidDestination = [ (model { destination = "/mnt/other/tiny"; }) ];
  invalidDestinationRoot = [ (model { destination = "/mnt/vault/lmstudio-models"; }) ];
  invalidRepository = [ (model { repository = "tiny"; }) ];
  invalidEmptyFiles = [ (model { files = [ ]; }) ];
  invalidSize = [
    (model {
      files = [
        {
          path = "tiny.gguf";
          inherit sha256;
          size = 0;
        }
      ];
    })
  ];
  invalidPath = [
    (model {
      files = [
        {
          path = "../tiny.gguf";
          inherit sha256;
          size = 16;
        }
      ];
    })
  ];

  typeRejected =
    models:
    let
      result = builtins.tryEval (builtins.deepSeq (evaluate models).config.instaNix.llm.manifest true);
    in
    !(result.success && result.value);

  invalidRevisionRejected = typeRejected invalidRevision;
  invalidShaRejected = typeRejected invalidSha;
  invalidDestinationRejected = typeRejected invalidDestination;
  invalidDestinationRootRejected = typeRejected invalidDestinationRoot;
  invalidRepositoryRejected = typeRejected invalidRepository;
  invalidSizeRejected = typeRejected invalidSize;
  invalidPathRejected = typeRejected invalidPath;

  defaultManifest = defaultConfig.instaNix.llm.manifest;
  validManifest = (evaluate valid).config.instaNix.llm.manifest;

  productionModels = laptopConfig.instaNix.llm.models;
  productionManifest = laptopConfig.instaNix.llm.manifest;
  productionManifestFile = laptopConfig.environment.etc."insta-nix/llm/models.json".source;
  productionHasPackage = builtins.any (
    package: (package.name or "") == "llm-pull"
  ) laptopConfig.environment.systemPackages;
  productionHasDownloader = laptopConfig.instaNix.llm.pullPackage != null;

  recoveryHasModule = laptopBaseConfig ? instaNix && laptopBaseConfig.instaNix ? llm;
  minimalHasModule = minimalConfig ? instaNix && minimalConfig.instaNix ? llm;
in
assert lib.assertMsg (defaultManifest.models == [ ]) "LLM model inventory must be empty until O08";
assert lib.assertMsg (defaultManifest.schema == 1) "LLM model manifest must use schema 1";
assert lib.assertMsg (
  defaultConfig.instaNix.llm.modelRoot == "/mnt/vault/lmstudio-models"
) "LLM model root is not the documented Vault path";
assert lib.assertMsg (
  defaultConfig.instaNix.llm.manifestPath == "/etc/insta-nix/llm/models.json"
) "LLM manifest path is not the documented path";
assert lib.assertMsg duplicateNamesRejected "duplicate model names must be rejected";
assert lib.assertMsg duplicateDestinationsRejected "duplicate model destinations must be rejected";
assert lib.assertMsg duplicateFilesRejected "duplicate model file paths must be rejected";
assert lib.assertMsg invalidRevisionRejected "branch or tag revisions must be rejected";
assert lib.assertMsg invalidShaRejected "invalid SHA-256 values must be rejected";
assert lib.assertMsg invalidDestinationRejected
  "destinations outside the model root must be rejected";
assert lib.assertMsg invalidDestinationRootRejected
  "the model root itself must not be a destination";
assert lib.assertMsg invalidRepositoryRejected "repositories must use owner/name form";
assert lib.assertMsg invalidEmptyFilesRejected "models must declare at least one file";
assert lib.assertMsg invalidSizeRejected "file sizes must be positive";
assert lib.assertMsg invalidPathRejected "file paths must not escape the destination";
assert lib.assertMsg (
  builtins.length validManifest.models == 1
  && (builtins.head validManifest.models).name == "tiny"
  && (builtins.head validManifest.models).enable == false
  && (builtins.head validManifest.models).quantization == "Q4_K_M"
) "valid model records must be disabled by default and preserve their pinned identity";
assert lib.assertMsg (
  productionModels == [ ]
) "production LLM model list must remain empty until O08";
assert lib.assertMsg (
  productionManifest.models == [ ]
) "production LLM model manifest must remain empty until O08";
assert lib.assertMsg productionHasDownloader "the llm-pull downloader must be exposed to consumers";
assert lib.assertMsg productionHasPackage "llm-pull must be present in system packages";
assert lib.assertMsg (
  !recoveryHasModule
) "recovery configuration must not import the workstation LLM module";
assert lib.assertMsg (
  !minimalHasModule
) "minimal configuration must not import the workstation LLM module";
pkgs.runCommand "check-llm-models"
  {
    inherit productionManifestFile;
    nativeBuildInputs = [ pkgs.jq ];
  }
  ''
    set -euo pipefail

    jq -e '
      .schema == 1
      and .modelRoot == "/mnt/vault/lmstudio-models"
      and (.models | type == "array")
      and (.models | length == 0)
    ' "$productionManifestFile" >/dev/null

    touch $out
  ''
