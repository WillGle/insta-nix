{ lib, ... }:
{
  options.instaNix.sway = {
    outputConfig = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Host-specific Sway output configuration.";
    };
    recorderDevice = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Stable VAAPI render device path for screen recording.";
    };
  };
}
