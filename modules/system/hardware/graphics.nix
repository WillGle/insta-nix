{ pkgs, ... }:
{
  # Hardware-generic graphics stack for the full desktop profile. Hosts with
  # vendor-specific needs (for example hosts/laptop's AMD OpenCL) add their
  # packages on top.
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      libva
      libva-utils
      libva-vdpau-driver
      mesa
      vulkan-loader
      vulkan-tools
      vulkan-validation-layers
    ];
    extraPackages32 = with pkgs.pkgsi686Linux; [
      libva
      libva-utils
      libva-vdpau-driver
    ];
  };
}
