{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    gcc
    clang
    gdb
    binutils
    cmake
    ninja
    gnumake
    pkg-config

    (python313.withPackages (pythonPackages: [ pythonPackages.pip ]))
    pipx
    uv

    nodejs_24
    pnpm
    yarn

    rustc
    cargo
    rustfmt
    clippy
    rust-analyzer
    restic
  ];
}
