{
  pkgs,
  instaNixData,
}:
pkgs.runCommand "check-backup-runtime"
  {
    nativeBuildInputs = with pkgs; [
      bash
      coreutils
      findutils
      gnugrep
      gnused
      jq
      util-linux
    ];

    BACKUP_DATA = "${../install/data.sh}";
    INSTA_NIX_DATA = "${instaNixData}/bin/insta-nix-data";
  }
  ''
    export HOME="$(mktemp -d)"
    bash ${./backup-runtime-test.sh}
    touch $out
  ''
