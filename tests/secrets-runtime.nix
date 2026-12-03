{
  pkgs,
  sopsInstall,
  secretsTools,
}:
pkgs.runCommand "secrets-runtime-test"
  {
    nativeBuildInputs = with pkgs; [
      age
      bash
      coreutils
      diffutils
      findutils
      gnugrep
      jq
      sops
    ];

    SECRET_CHECK = "${secretsTools}/bin/secret-check";
    SOPS_GUARD = "${secretsTools}/bin/sops-install-guard";
    SOPS_INSTALL = "${sopsInstall}/bin/sops-install-secrets";
  }
  ''
    export HOME="$(mktemp -d)"
    bash ${./secrets-runtime-test.sh}
    touch $out
  ''
