{
  lib,
  pkgs,
  pkgsUnstable,
  ...
}:
{
  imports = [ ./graphics.nix ];

  services.xserver.videoDrivers = [ "amdgpu" ];

  # Prefer newer amdgpu firmware over stable copies on path collisions.
  hardware.firmware = lib.mkBefore [ pkgsUnstable.linux-firmware ];

  # Keep system Mesa on stable: mixing unstable drivers with stable libdrm
  # broke Steam, CS2, VA-API, and Chromium acceleration. Scope unstable RADV
  # to llama.cpp with matching libdrm in modules/system/llm.
  hardware.graphics.extraPackages = with pkgs; [
    mesa.opencl
    # Keep the AMD OpenCL ICD for clinfo and other OpenCL consumers.
    rocmPackages.clr
    rocmPackages.clr.icd
  ];
}
