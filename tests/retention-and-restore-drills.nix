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
    RESTORE_DRILL = ../modules/system/backup/assets/restore-drill.sh;
  }
  ''
    export HOME="$(mktemp -d)"
    bash ${./retention-and-restore-drills-test.sh}
    touch $out
  ''
