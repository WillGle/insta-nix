_: {
  # Small, disposable host used by CI to boot the shared base in a VM.
  # The test harness provides the disk and boot loader; do not add hardware
  # or storage policy here.
  imports = [
    ../../base/default.nix
    ../../modules/users/will/default.nix
  ];

  primaryUser.username = "will";

  system.stateVersion = "25.11";
}
