{
  lib,
  pkgs,
  ...
}:
{
  # NixOS owns Blueman's D-Bus integration and mechanism service.
  # The shared overlay removes competing launchers so Home Manager alone
  # starts the applet from the same package build.
  services.blueman.enable = lib.mkForce false;
  services.dbus.packages = [ pkgs.blueman ];
  systemd.packages = [ pkgs.blueman ];
  environment.systemPackages = [ pkgs.blueman ];

}
