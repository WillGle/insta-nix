# Synthetic test-only controller key slot; no private key in repo. Built
# separately from production recovery-iso (which uses hosts/laptop/ssh-keys.nix).
_: {
  users.users.recovery.openssh.authorizedKeys.keys =
    let
      keyFile = builtins.getEnv "D03_TEST_AUTHORIZED_KEY";
    in
    if keyFile != "" && builtins.pathExists keyFile then [ (builtins.readFile keyFile) ] else [ ];
}
