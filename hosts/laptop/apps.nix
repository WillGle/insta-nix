{
  # Laptop-owned Flatpak inventory. This is policy, not a shared workstation
  # profile. Scope is explicit: user apps stay in user scope and Signal stays in
  # system scope. Versions are documentation only; no commit pin is recorded
  # until it is verified against Flathub.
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
