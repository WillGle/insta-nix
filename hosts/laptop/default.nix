{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
{
  # The host is the composition root. Heavy or optional modules (gaming, LLM,
  # external tools, Flatpak inventory) are imported only where the host needs
  # them; there is no shared workstation profile that pulls everything in.
  imports = [
    ./common.nix
    ./capabilities.nix
    ./power.nix
    ./packages.nix
    ./backup.nix
    ./apps.nix
    ../../modules/system/maintenance
    ../../modules/system/hardware
    ../../modules/system/hardware/graphics-amd.nix
    ../../modules/system/llm
    ../../modules/system/secrets
    ../../modules/system/backup
    ../../modules/system/power
    ../../modules/system/gaming.nix
    ../../modules/desktop/default.nix
    ../../modules/system/development
    ../../modules/applications/flatpak-reconcile.nix
    ../../modules/applications/developer-tools.nix
    inputs.rofi-hub.nixosModules.default
  ];

  networking = {

    firewall = {
      # ProtonVPN replies use the physical NIC; strict reverse-path filtering
      # drops them. Force loose mode to preserve asymmetric routing.
      checkReversePath = lib.mkForce "loose";
      trustedInterfaces = [
        "proton0"
      ];
    };
  };

  # The machine owner accepts near-root group access for daily administration.
  users.users.${config.primaryUser.username} = {
    shell = pkgs.fish;
    extraGroups = [
      "video"
      "input"
      "seat"
      "audio"
      "dialout"
      "bluetooth"
      "docker"
      "render"
      "wireshark"
    ];
  };

  programs.fish = {
    enable = true;
    # Translate the NixOS environment once at build time instead of spawning
    # bash/fenv on every interactive shell start.
    useBabelfish = true;
  };

  # Home Manager owns ll; remove the competing NixOS default.
  environment.shellAliases.ll = lib.mkForce null;

  services = {
    rofi-apps = {
      atomic-note.enable = true;
      calendar.enable = true;
      clipboard.enable = true;
      keybinds.enable = true;
      network.enable = true;
      screen-time.enable = true;
      menu.enable = true;
    };

    tailscale.enable = true;
    openlogi.enable = true;

    udev = {
      extraRules = ''
        # FiiO DAC (JadeAudio JA11 / SNOWSKY Melody) for WebHID access
        ATTRS{idVendor}=="2972", ATTRS{idProduct}=="0126", MODE="0660", TAG+="uaccess"
      '';

      packages = [
        (pkgs.writeTextFile {
          name = "usb-hid-uaccess";
          destination = "/etc/udev/rules.d/70-usb-hid-uaccess.rules";
          text = ''
            SUBSYSTEM=="hidraw", SUBSYSTEMS=="usb", TAG+="uaccess"
          '';
        })
      ];
    };
  };

  # Limit parallel builds and tmpfs use to leave RAM for the APU and LLMs.
  nix.settings.max-jobs = lib.mkForce 1;
  boot.tmp.tmpfsSize = lib.mkForce "25%";

}
