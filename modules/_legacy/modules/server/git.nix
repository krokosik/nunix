# Server-only Home Manager git settings (no keyring or browser available).
{ lib, ... }:
{
  home-manager.sharedModules = lib.singleton {
    programs.git.settings.credential.helper = lib.singleton "cache --timeout 3600";
    programs.git-credential-oauth.extraFlags = lib.singleton "--device";
  };
}
