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

  cfg = config.instaNix.llm;

  pathComponent = part: part != "" && part != "." && part != "..";
  isSafeRelativePath =
    path: path != "" && !(lib.hasPrefix "/" path) && lib.all pathComponent (lib.splitString "/" path);
  isSafeAbsolutePath =
    path:
    path != "/"
    && lib.hasPrefix "/" path
    && lib.all pathComponent (lib.splitString "/" (lib.removePrefix "/" path));

  cleanRoot = lib.removeSuffix "/" cfg.modelRoot;
  isUnderModelRoot = path: path == cleanRoot || lib.hasPrefix "${cleanRoot}/" path;

  modelName = types.strMatching "^[a-z0-9][a-z0-9._-]*$";
  repositoryName = types.strMatching "^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$";
  revision = types.strMatching "^[a-f0-9]{40}$";
  sha256 = types.strMatching "^[a-f0-9]{64}$";
  quantization = types.strMatching "^[A-Za-z0-9._+-]+$";

  modelFile = types.submodule {
    options = {
      path = mkOption {
        type = types.addCheck types.str isSafeRelativePath;
        description = "Relative file path exactly as published at the pinned revision.";
        example = "Qwen3-Coder-30B-A3B-Instruct-UD-Q4_K_XL-00001-of-00002.gguf";
      };

      sha256 = mkOption {
        type = sha256;
        description = "Expected SHA-256 of the complete file.";
      };

      size = mkOption {
        type = types.ints.positive;
        description = "Exact file size in bytes, used for plan disk accounting.";
      };
    };
  };

  model = types.submodule {
    options = {
      name = mkOption {
        type = modelName;
        description = "Stable inventory name.";
      };

      repository = mkOption {
        type = repositoryName;
        description = "Verified HuggingFace repository in owner/name form.";
        example = "owner/model-GGUF";
      };

      revision = mkOption {
        type = revision;
        description = "Immutable 40-character HuggingFace commit revision. Branches and tags are rejected.";
      };

      quantization = mkOption {
        type = quantization;
        description = "Exact quantization identity recorded with the file set.";
        example = "UD-Q4_K_XL";
      };

      destination = mkOption {
        type = types.addCheck types.str (
          path: isSafeAbsolutePath path && path != cleanRoot && isUnderModelRoot path
        );
        description = "Absolute model directory below instaNix.llm.modelRoot.";
      };

      files = mkOption {
        type = types.addCheck (types.listOf modelFile) (files: files != [ ]);
        default = [ ];
        description = "Exact file and shard set for the pinned revision.";
      };

      enable = mkOption {
        type = types.bool;
        default = false;
        description = "Whether this approved model is eligible for explicit reconciliation.";
      };
    };
  };

  duplicateNames = lib.unique (
    lib.filter (name: (lib.count (candidate: candidate.name == name) cfg.models) > 1) (
      map (entry: entry.name) cfg.models
    )
  );

  duplicateDestinations = lib.unique (
    lib.filter (
      destination:
      (lib.count (candidate: lib.removeSuffix "/" candidate.destination == destination) cfg.models) > 1
    ) (map (entry: lib.removeSuffix "/" entry.destination) cfg.models)
  );

  duplicateFiles = lib.filter (
    entry: lib.length (lib.unique (map (file: file.path) entry.files)) != lib.length entry.files
  ) cfg.models;

  emptyFileSets = lib.filter (entry: entry.files == [ ]) cfg.models;

  manifest = {
    schema = 1;
    modelRoot = cleanRoot;
    models = map (entry: {
      inherit (entry)
        name
        repository
        revision
        quantization
        destination
        enable
        ;
      files = map (file: {
        inherit (file)
          path
          sha256
          size
          ;
      }) entry.files;
    }) cfg.models;
  };
in
{
  options.instaNix.llm = {
    memoryBudgetGiB = mkOption {
      type = types.nullOr types.ints.positive;
      default = null;
      description = "Host override for llmfit's detected memory budget.";
    };

    modelRoot = mkOption {
      type = types.addCheck types.str isSafeAbsolutePath;
      default = "/mnt/vault/lmstudio-models";
      description = "Approved root for model destinations; normally the Vault model store.";
    };

    manifestPath = mkOption {
      type = types.str;
      default = "/etc/insta-nix/llm/models.json";
      description = "Path to the Nix-generated LLM model manifest.";
    };

    models = mkOption {
      type = types.listOf model;
      default = [ ];
      description = ''
        Approved optional LLM models. Empty until O08 owner selection.
        Records default to disabled and are never downloaded during
        evaluation, build, or activation.
      '';
    };

    manifest = mkOption {
      type = types.attrsOf types.anything;
      readOnly = true;
      default = manifest;
      description = "Machine-readable LLM model inventory.";
    };

    pullPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      internal = true;
      description = "The llm-pull downloader package, wired by the LLM module.";
    };
  };

  config = {
    assertions = [
      {
        assertion = duplicateNames == [ ];
        message = ''
          instaNix.llm.models contains duplicate names:
          ${lib.concatStringsSep ", " duplicateNames}
        '';
      }
      {
        assertion = duplicateDestinations == [ ];
        message = ''
          instaNix.llm.models contains duplicate destinations:
          ${lib.concatStringsSep ", " duplicateDestinations}
        '';
      }
      {
        assertion = duplicateFiles == [ ];
        message = ''
          instaNix.llm.models contains duplicate file paths in:
          ${lib.concatStringsSep ", " (map (entry: entry.name) duplicateFiles)}
        '';
      }
      {
        assertion = emptyFileSets == [ ];
        message = ''
          instaNix.llm.models must list at least one file in:
          ${lib.concatStringsSep ", " (map (entry: entry.name) emptyFileSets)}
        '';
      }
    ];
  };
}
