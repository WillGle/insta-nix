# D03: custom recovery ISO. Pinned official NixOS ISO modules from the locked
# nixpkgs; no generic Linux bootstrap; no workstation duplication; no model
# data; no embedded secrets/private keys; no auto-format/auto-install on boot.
{
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  # Production controller public keys only. Empty until owner-approved
  # enrollment in hosts/laptop/ssh-keys.nix. NO synthetic keys in production;
  # synthetic keys are used only in tests. No private key is embedded.
  controllerKeys = import ./laptop/ssh-keys.nix;
  inventory = import ./laptop/inventory.nix { inherit lib; };
in
{
  boot.zfs.forceImportRoot = false;

  imports = [
    # Pinned official NixOS minimal installer modules (locked flake nixpkgs).
    (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")
    ../modules/system/inventory.nix
  ];

  system.stateVersion = "25.11";
  networking = {
    hostName = "recovery-iso";
    useDHCP = lib.mkDefault true;
    networkmanager.enable = true;
    firewall = {
      enable = true;
      allowedTCPPorts = [ 22 ];
    };
  };

  instaNix.inventory = inventory;

  # Native NixOS installation tools; no generic Linux bootstrap, no remote
  # scripts, no full workstation package set, no model data.
  environment.systemPackages = with pkgs; [
    git
    restic
    coreutils
    gnused
    util-linux
    e2fsprogs
    dosfstools
    nvme-cli
    smartmontools
    openssh
    jq
    bash
    python3
    curl
    nixos-install-tools
    # ISO contents are mounted at /iso by the official installer module.
    (writeShellScriptBin "recovery-doctor" ''
      exec ${bash}/bin/bash /iso/scripts/doctor.sh "$@"
    '')
    (writeShellScriptBin "recovery-preflight" ''
      exec ${bash}/bin/bash /iso/install/preflight.sh "$@"
    '')
    (writeShellScriptBin "insta-nix-bootstrap" ''
      exec ${bash}/bin/bash /iso/install.sh --menu
    '')
  ];

  # Include current installer scripts + inventory validator in the ISO.
  isoImage.contents = [
    {
      source = ../install.sh;
      target = "/install.sh";
    }
    {
      source = ../install;
      target = "/install";
    }
    {
      source = ../modules/lib;
      target = "/lib";
    }
    {
      source = ./.;
      target = "/hosts";
    }
    {
      source = ../scripts;
      target = "/scripts";
    }
    {
      source = ./recovery-iso.nix;
      target = "/recovery-iso.nix";
    }
    {
      source = ../docs/guides/INSTALL.md;
      target = "/INSTALL.md";
    }
  ];

  # Default networking: Ethernet/DHCP. Secret Wi-Fi bootstrap is SEPARATE and
  # contains no embedded secrets; no auto-connect Wi-Fi with secrets on boot.

  # SSH server; approved controller public key only; no root login; no password;
  # no unauthenticated server. Temporary authorized user with least privilege.
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitEmptyPasswords = false;
      AllowUsers = [ "recovery" ];
      PubkeyAuthentication = true;
      AuthenticationMethods = "publickey";
      # Host identity verification is via console / pre-established trusted
      # mechanism; no embedded private host key. See INSTALL/docs.
    };
  };

  users = {
    mutableUsers = false;
    users.root = {
      hashedPassword = lib.mkForce "!"; # no root password login
      initialHashedPassword = lib.mkForce "!";
    };
    users.recovery = {
      isNormalUser = true;
      description = "Temporary approved recovery controller";
      # Not in wheel by default: no blanket remote root. Explicitly approved
      # installation escalation happens on console / via separate owner step.
      extraGroups = [ ];
      openssh.authorizedKeys.keys = controllerKeys; # approved controller pubkey only
      hashedPassword = "!";
      initialHashedPassword = "!";
      shell = pkgs.bash;
    };
  };

  security.sudo.enable = true;
  security.sudo.wheelNeedsPassword = true;

  # No auto-format, no auto-install on boot; recovery can run doctor/preflight
  # WITHOUT secrets; installation remains explicitly gated.
  systemd.services = { };

  # ISO build attribute used by flake output.
  isoImage.makeEfiBootable = true;

  # No secrets embedded anywhere; no synthetic marker in production output.
}
