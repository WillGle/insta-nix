{ lib, ... }:
{
  options.instaNix.inventory = lib.mkOption {
    type = lib.types.attrsOf lib.types.anything;
    readOnly = true;
    description = ''
      Single host-owned immutable machine inventory. No credentials, private
      keys, Wi-Fi secrets, password hashes, or generated policy output.
    '';
  };
}
