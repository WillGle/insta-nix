{
  pkgs,
  lib,
  ...
}:
{
  # Laptop identity and composition. The full desktop/user stack lives in
  # modules/profiles/will; this host adds the machine's hardware policy.
  imports = [
    ./common.nix
    ./capabilities.nix
    ./power.nix
    ./backup.nix
    ../../modules/profiles/will
    ../../modules/system/hardware/graphics-amd.nix
  ];

  services = {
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
