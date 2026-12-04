{ pkgs, ... }:
{
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "insta-nix";
      runtimeInputs = with pkgs; [
        bash
        coreutils
        git
        python3
        util-linux
      ];
      text = builtins.readFile ../../scripts/insta-nix;
    })
  ];
}
