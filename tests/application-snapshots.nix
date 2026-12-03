{ pkgs, appSnapshot }:
pkgs.runCommand "check-application-consistent-snapshots"
  {
    nativeBuildInputs = with pkgs; [
      bash
      coreutils
      findutils
      gnugrep
      gnused
      jq
      sqlite
      util-linux
    ];

    APP_SNAPSHOT = "${appSnapshot}/bin/insta-nix-app-snapshot";
    SQLITE = "${pkgs.sqlite}/bin/sqlite3";
  }
  ''
    export HOME="$(mktemp -d)"
    bash ${./application-snapshots-test.sh}
    touch $out
  ''
