{
  pkgs,
  pkgsUnstable,
  self,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
in
{
  # Personal applications belong to the user profile. Genuinely system-wide
  # tools, services, and desktop integration live in environment.systemPackages
  # under modules/profiles/will/packages.nix or a machine-specific host.
  #
  # Self-updating GUI apps come from Flathub instead: Brave, VS Code,
  # Obsidian, Discord, LosslessCut, Zotero, and Signal. The CAD/EDA/3D tools are also
  # Flathub apps: org.kicad.KiCad, org.freecad.FreeCAD,
  # org.openscad.OpenSCAD, org.blender.Blender, and org.librepcb.LibrePCB.
  home.packages = with pkgs; [
    # Editors & search
    # Zed is packaged here because its Flatpak cannot access /etc/nixos.
    pkgsUnstable.zed-editor
    neovim
    recoll

    # Browsers (Brave is installed from Flathub as com.brave.Browser)
    firefox

    # Office & productivity
    gsimplecal
    wpsoffice
    pkgsUnstable.xournalpp

    # Downloads
    self.packages.${system}.misterdownloadmanager

    # Media apps
    evince
    guvcview
    imv
    self.packages.${system}.lightworks
    loupe
    vlc
    tauon
    wavpack

    # System GUI apps
    baobab
    gnome-disk-utility
    mission-center
    nautilus
    networkmanagerapplet
    pavucontrol
    pkgsUnstable.proton-vpn
    qpwgraph
  ];
}
