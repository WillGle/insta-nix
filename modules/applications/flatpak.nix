{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;

  flathubUrl = "https://dl.flathub.org/repo/flathub.flatpakrepo";

  # Flatpak IDs are reverse-DNS identifiers. Branch names follow the same
  # restricted character set used by Flatpak refs.
  flatpakId = types.strMatching "^[A-Za-z0-9_][A-Za-z0-9_-]*(\\.[A-Za-z0-9_][A-Za-z0-9_-]*)+$";
  remoteName = types.strMatching "^[A-Za-z0-9_][A-Za-z0-9._-]*$";
  branchName = types.strMatching "^[A-Za-z0-9_][A-Za-z0-9._-]*$";
  commitHash = types.strMatching "^[0-9a-f]{64}$";

  application = types.submodule {
    options = {
      id = mkOption {
        type = flatpakId;
        description = "Flatpak application or runtime ID.";
        example = "com.brave.Browser";
      };

      scope = mkOption {
        type = types.enum [
          "user"
          "system"
        ];
        description = "Installation scope. This is never inferred or changed automatically.";
      };

      remote = mkOption {
        type = remoteName;
        default = "flathub";
        description = "Remote name used for this ref.";
      };

      branch = mkOption {
        type = branchName;
        default = "stable";
        description = "Flatpak branch.";
      };

      kind = mkOption {
        type = types.enum [
          "app"
          "runtime"
        ];
        default = "app";
        description = "Whether the ref is an application or a runtime/extension.";
      };

      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Whether this ref is part of the desired inventory.";
      };

      commit = mkOption {
        type = types.nullOr commitHash;
        default = null;
        description = ''
          Optional pinned OSTree commit. Leave null unless the commit has been
          verified to exist in the configured remote.
        '';
      };

      version = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Documented upstream version. This is informational only; it is not
          used for reconciliation or commit pinning.
        '';
      };
    };
  };

  apps = config.instaNix.flatpak.apps;
  remotes = config.instaNix.flatpak.remotes;

  refKey = app: "${app.scope}:${app.id}:${app.branch}";
  refKeys = map refKey apps;
  duplicateKeys = lib.unique (
    lib.filter (key: (lib.count (candidate: candidate == key) refKeys) > 1) refKeys
  );

  unknownRemotes = lib.unique (
    map (app: app.remote) (lib.filter (app: !(builtins.hasAttr app.remote remotes)) apps)
  );

  manifest = {
    schema = 1;
    inherit remotes;
    apps = map (app: {
      inherit (app)
        id
        scope
        remote
        branch
        kind
        enable
        commit
        version
        ;
    }) apps;
  };
in
{
  options.instaNix.flatpak = {
    remotes = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            url = mkOption {
              type = types.str;
              description = "Remote repository URL.";
            };
          };
        }
      );
      default = {
        flathub.url = flathubUrl;
      };
      description = "Named Flatpak remotes available to the inventory.";
    };

    apps = mkOption {
      type = types.listOf application;
      default = [ ];
      description = ''
        Declarative Flatpak inventory owned by workstation or host policy.
        Records include explicit scope, remote, branch, app/runtime kind,
        enable flag, and an optional verified commit pin.
      '';
    };

    manifest = mkOption {
      type = types.attrsOf types.anything;
      readOnly = true;
      default = manifest;
      description = "Machine-readable inventory consumed by the B02 reconciler.";
    };
  };

  config = {
    assertions = [
      {
        assertion = duplicateKeys == [ ];
        message = ''
          instaNix.flatpak.apps contains duplicate scope+id+branch records:
          ${lib.concatStringsSep ", " duplicateKeys}
        '';
      }
      {
        assertion = unknownRemotes == [ ];
        message = ''
          instaNix.flatpak.apps references unknown remotes:
          ${lib.concatStringsSep ", " unknownRemotes}
        '';
      }
      {
        assertion = (remotes.flathub.url or null) == flathubUrl;
        message = "instaNix.flatpak.remotes.flathub.url must be ${flathubUrl}.";
      }
    ];

    # Generate the single source of truth as a read-only system artifact. This
    # only writes configuration during the build; it never installs a Flatpak.
    environment.etc."insta-nix/flatpak/manifest.json".text = builtins.toJSON manifest;
  };
}
