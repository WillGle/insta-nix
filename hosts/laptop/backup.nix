{ config, ... }:
{
  # C02 backup policy is owned by the laptop host, not by a shared profile.
  # Backup is imported but production remains disabled. O03 NAS details and
  # independent recovery credentials, owner-approved sources, and C01 secrets
  # enrollment are still required. This is a proposed allowlist, not an enabled
  # source set; nothing is implicitly taken from $HOME.
  instaNix.backup = {
    enable = false;
    repository = ""; # disabled placeholder until O03 enrollment
    remoteApproved = false;
    sources =
      let
        home = "/home/${config.primaryUser.username}";
      in
      {
        documents = {
          path = "${home}/Documents";
          required = true;
          description = "Proposed documents; owner approval required";
        };
        projects = {
          path = "${home}/Projects";
          required = true;
          description = "Proposed project source; owner approval required; build outputs are excluded";
        };
        wallpapers = {
          path = "${home}/Pictures/Wallpapers";
          required = false;
          description = "Proposed wallpapers; owner approval required";
        };
        vault-data = {
          path = "/mnt/vault/data";
          required = false;
          description = "Proposed Vault data; owner approval required; mount identity is verified at runtime";
        };
      };
  };
}
