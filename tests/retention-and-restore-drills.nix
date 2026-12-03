{ pkgs, dataSh }:
pkgs.runCommand "check-retention-and-restore-drills"
  {
    nativeBuildInputs = with pkgs; [
      bash
      coreutils
      findutils
      gnugrep
      gnused
      jq
      restic
      util-linux
    ];
    DATA_SH = dataSh;
  }
  ''
    export HOME="$(mktemp -d)"
    bash ${./retention-and-restore-drills-test.sh}
    touch $out
  ''
