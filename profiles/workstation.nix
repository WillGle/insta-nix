{ inputs, ... }:
{
  imports = [
    ../modules/system/maintenance
    ../modules/system/hardware
    ../modules/system/hardware/graphics-amd.nix
    ../modules/system/llm
    ../modules/system/power
    ../modules/system/gaming.nix
    ../modules/desktop/default.nix
    ../modules/system/development
    inputs.rofi-hub.nixosModules.default
  ];
}
