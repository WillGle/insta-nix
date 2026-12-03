{
  pkgs,
  reconciler,
  manifest,
}:
let
  fakeManager = pkgs.writeShellScript "fake-developer-manager" (
    builtins.readFile ./fake-developer-manager.sh
  );
  fakeUv = pkgs.runCommand "fake-uv" { } ''
    mkdir -p $out/bin
    ln -s ${fakeManager} $out/bin/uv
  '';
  fakeNpm = pkgs.runCommand "fake-npm" { } ''
    mkdir -p $out/bin
    ln -s ${fakeManager} $out/bin/npm
  '';
  productionManifest = pkgs.writeText "developer-tools-production-manifest.json" (
    builtins.toJSON manifest
  );
in
pkgs.runCommand "check-developer-tools-reconcile"
  {
    nativeBuildInputs = with pkgs; [
      bash
      coreutils
      gawk
      gnugrep
      jq
      util-linux
    ];
    RECONCILER = "${reconciler}/bin/developer-tools-reconcile";
    FAKE_UV = "${fakeUv}/bin/uv";
    FAKE_NPM = "${fakeNpm}/bin/npm";
    PRODUCTION_MANIFEST = "${productionManifest}";
  }
  ''
    bash ${./developer-tools-reconcile-test.sh}
    touch $out
  ''
