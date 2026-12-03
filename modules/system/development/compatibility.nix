{
  config,
  lib,
  pkgs,
  ...
}:
{
  programs = {
    nix-ld.enable = true;
    nix-ld.libraries = with pkgs; [
      stdenv.cc.cc
      stdenv.cc.cc.lib
      zlib
      fuse3
      icu
      nss
      openssl
      curl
      expat
      # OpenCode is installed from its upstream binary and reads the clipboard
      # through libwayland-client at runtime.
      wayland
      # X11 fallback for compositors without data-control support.
      libxcb
    ];
  };

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "with-nix-runtime" ''
      if [ "$#" -eq 0 ]; then
        echo "usage: with-nix-runtime COMMAND [ARG...]" >&2
        exit 2
      fi
      export LD_LIBRARY_PATH="${lib.makeLibraryPath config.programs.nix-ld.libraries}${"$"}{LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec "$@"
    '')
  ];
}
