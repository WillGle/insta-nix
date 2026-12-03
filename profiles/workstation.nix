{ config, inputs, ... }:
{
  imports = [
    ../modules/system/maintenance
    ../modules/system/hardware
    ../modules/system/hardware/graphics-amd.nix
    ../modules/system/llm
    ../modules/system/secrets
    ../modules/system/backup
    ../modules/system/power
    ../modules/system/gaming.nix
    ../modules/desktop/default.nix
    ../modules/system/development
    ../modules/applications/flatpak-reconcile.nix
    ../modules/applications/developer-tools.nix
    inputs.rofi-hub.nixosModules.default
  ];

  # C02 backup is imported but production remains disabled. O03 NAS details
  # and independent recovery credentials, owner-approved sources, and C01
  # secrets enrollment are still required. This is a proposed allowlist, not
  # an enabled source set; nothing is implicitly taken from $HOME.
  instaNix.backup = {
    enable = false;
    repository = ""; # disabled placeholder until O03 enrollment
    remoteApproved = false;
    sources =
      let
        home = "/home/${config.primaryUser.username}";
      in
      {
        documents = {
          path = "${home}/Documents";
          required = true;
          description = "Proposed documents; owner approval required";
        };
        projects = {
          path = "${home}/Projects";
          required = true;
          description = "Proposed project source; owner approval required; build outputs are excluded";
        };
        wallpapers = {
          path = "${home}/Pictures/Wallpapers";
          required = false;
          description = "Proposed wallpapers; owner approval required";
        };
        vault-data = {
          path = "/mnt/vault/data";
          required = false;
          description = "Proposed Vault data; owner approval required; mount identity is verified at runtime";
        };
      };
  };

  # Workstation-owned Flatpak inventory. Scope is explicit: user apps stay in
  # user scope and Signal stays in system scope. Versions are documentation
  # only; no commit pin is recorded until it is verified against Flathub.
  instaNix.flatpak.apps = [
    {
      id = "com.brave.Browser";
      scope = "user";
      version = "1.99.55";
    }
    {
      id = "com.discordapp.Discord";
      scope = "user";
      version = "1.0.168";
    }
    {
      id = "com.visualstudio.code";
      scope = "user";
      version = "1.139.1";
    }
    {
      id = "md.obsidian.Obsidian";
      scope = "user";
      version = "1.15.0";
    }
    {
      id = "no.mifi.losslesscut";
      scope = "user";
      version = "3.69.0";
    }
    {
      id = "org.zotero.Zotero";
      scope = "user";
      version = "10.0.8";
    }
    {
      id = "org.blender.Blender";
      scope = "user";
      version = "5.2";
    }
    {
      id = "org.freecad.FreeCAD";
      scope = "user";
      version = "1.1.4";
    }
    {
      id = "org.kicad.KiCad";
      scope = "user";
      version = "10.0.8";
    }
    {
      id = "org.librepcb.LibrePCB";
      scope = "user";
      version = "2.1.1";
    }
    {
      id = "org.openscad.OpenSCAD";
      scope = "user";
      version = "2021.01";
    }
    {
      id = "org.signal.Signal";
      scope = "system";
      version = "8.34.0";
    }

    # Optional KiCad libraries. These are disabled until availability and a
    # compatible branch are verified for the installed KiCad version.
    {
      id = "org.kicad.KiCad.Library.Footprints";
      scope = "user";
      kind = "runtime";
      enable = false;
    }
    {
      id = "org.kicad.KiCad.Library.Packages3D";
      scope = "user";
      kind = "runtime";
      enable = false;
    }
    {
      id = "org.kicad.KiCad.Library.Symbols";
      scope = "user";
      kind = "runtime";
      enable = false;
    }
    {
      id = "org.kicad.KiCad.Library.Templates";
      scope = "user";
      kind = "runtime";
      enable = false;
    }
  ];
}
