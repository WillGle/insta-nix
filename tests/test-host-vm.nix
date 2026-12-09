_: {
  name = "insta-nix-test-host";
  # Keep the test node's Nixpkgs writable so the shared base module can set
  # nixpkgs.config.allowUnfree.
  node.pkgsReadOnly = false;
  nodes.machine = {
    imports = [ ../hosts/test/default.nix ];
    virtualisation = {
      memorySize = 1024;
      diskSize = 2048;
    };
  };

  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("test -e /etc/NIXOS")
    machine.succeed("getent passwd will")
    machine.succeed("systemctl is-system-running --wait")
  '';
}
