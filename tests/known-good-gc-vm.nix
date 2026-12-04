_: {
  name = "known-good-gc-protection";
  nodes.machine = { pkgs, ... }: {
    environment.systemPackages = [ pkgs.python3 ];
    system.extraDependencies = [ ../install/known_good_root.py ];
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("mkdir -p /tmp/e03-gc-fixture")
    machine.succeed("printf synthetic > /tmp/e03-gc-fixture/data")
    first = machine.succeed("nix-store --add /tmp/e03-gc-fixture").strip()
    machine.succeed("python3 ${../install/known_good_root.py} plan --system " + first)
    machine.succeed("python3 ${../install/known_good_root.py} apply --system " + first)
    machine.succeed(f"test $(readlink -f /nix/var/nix/gcroots/insta-nix/known-good) = {first}")
    machine.succeed(f"nix-store --query --roots {first} | grep -Fx '/nix/var/nix/gcroots/insta-nix/known-good -> {first}'")
    machine.succeed("nix-store --gc")
    machine.succeed(f"test -f {first}/data")
    machine.succeed("mkdir -p /tmp/e03-gc-previous")
    machine.succeed("printf previous > /tmp/e03-gc-previous/data")
    second = machine.succeed("nix-store --add /tmp/e03-gc-previous").strip()
    # Rotating must keep the previous generation protected until both the new
    # and old roots are independently recognized.
    machine.succeed("python3 ${../install/known_good_root.py} apply --system " + second)
    machine.succeed(f"test $(readlink -f /nix/var/nix/gcroots/insta-nix/known-good) = {second}")
    machine.succeed(f"test $(readlink -f /nix/var/nix/gcroots/insta-nix/known-good.previous) = {first}")
    machine.succeed("nix-store --gc")
    machine.succeed(f"test -f {first}/data")
    machine.succeed(f"test -f {second}/data")
    # Reapplying the same generation is idempotent.
    machine.succeed("python3 ${../install/known_good_root.py} apply --system " + second)
    machine.succeed(f"test $(readlink -f /nix/var/nix/gcroots/insta-nix/known-good) = {second}")
    # Unsafe system paths fail before creating a root.
    status, output = machine.execute("python3 ${../install/known_good_root.py} apply --system /tmp/e03-gc-fixture 2>&1")
    assert status != 0 and "Nix store path" in output, (status, output)
    machine.succeed("rm /nix/var/nix/gcroots/insta-nix/known-good /nix/var/nix/gcroots/insta-nix/known-good.previous")
    machine.succeed("nix-store --gc")
    machine.fail(f"test -e {first}")
    machine.fail(f"test -e {second}")
  '';
}
