{
  pkgs,
  reconciler,
  manifest,
}:
let
  fakeFlatpak = pkgs.writeShellScript "fake-flatpak" (builtins.readFile ./fake-flatpak.sh);
  productionManifest = pkgs.writeText "flatpak-production-manifest.json" (builtins.toJSON manifest);
in
pkgs.runCommand "check-flatpak-reconcile"
  {
    nativeBuildInputs = with pkgs; [
      bash
      coreutils
      gawk
      gnugrep
      jq
      util-linux
    ];
    RECONCILER = "${reconciler}/bin/flatpak-reconcile";
    FAKE_FLATPAK = "${fakeFlatpak}";
    PRODUCTION_MANIFEST = "${productionManifest}";
  }
  ''
    bash ${./flatpak-reconcile-test.sh}
    touch $out
  ''
