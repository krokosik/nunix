{ config, ... }:
{
  flake.modules.nixos.server-git = {
    home-manager.sharedModules = [ config.flake.modules.homeManager.server-git ];
  };

  # Server-only Home Manager git settings (no keyring or browser available).
  flake.modules.homeManager.server-git =
    { lib, ... }:
    {
      programs.git.settings.credential.helper = lib.singleton "cache --timeout 3600";
      programs.git-credential-oauth.extraFlags = lib.singleton "--device";
    };
}
