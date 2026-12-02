{
  # Desktop-only Home Manager git settings (keyring available).
  flake.modules.nixos.desktop-git =
    { lib, ... }:
    {
      home-manager.sharedModules = lib.singleton (
        { config, ... }:
        {
          programs.git.settings.credential.helper = lib.singleton (
            lib.meta.getExe' config.programs.git.package "git-credential-libsecret"
          );
        }
      );
    };
}
