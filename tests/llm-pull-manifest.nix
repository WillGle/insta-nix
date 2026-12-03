{
  pkgs,
  llmPull,
}:
let
  fakeHf = pkgs.writeShellScript "fake-hf" (builtins.readFile ./fake-hf.sh);
  fakeCurl = pkgs.runCommand "fake-curl" { } ''
    mkdir -p $out/bin
    ln -s ${fakeHf} $out/bin/curl
  '';
  fakeDf = pkgs.runCommand "fake-df" { } ''
    mkdir -p $out/bin
    ln -s ${fakeHf} $out/bin/df
  '';
in
pkgs.runCommand "check-llm-pull-manifest"
  {
    nativeBuildInputs = with pkgs; [
      bash
      coreutils
      findutils
      gawk
      gnugrep
      gnused
      jq
      util-linux
    ];
    LLM_PULL = "${llmPull}/bin/llm-pull";
    FAKE_CURL = "${fakeCurl}/bin/curl";
    FAKE_DF = "${fakeDf}/bin/df";
  }
  ''
    bash ${./llm-pull-manifest-test.sh}
    touch $out
  ''
