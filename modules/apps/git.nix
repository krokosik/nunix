{
  flake.modules.homeManager = {
    git-common =
      {
        osConfig,
        ...
      }:
      {
        programs = {
          git = {
            enable = true;
            package = osConfig.programs.git.package;

            lfs.enable = true;

            settings = {
              pull.rebase = true;
              init.defaultBranch = "main";
              push.autoSetupRemote = true;
              core.editor = "nvim";
              advice.mergeConflict = false;
              # credential.helper is set by the desktop-git and server-git aspects below.
            };
          };

          git-credential-oauth.enable = true;
        };
      };

    git = {
      programs.git.settings.user = {
        name = "krokosik";
        email = "krokosik@pm.me";
      };
    };

    desktop-git =
      { config, lib, ... }:
      let
        inherit (lib.lists) singleton;
        inherit (lib.meta) getExe';
      in
      {
        programs.git.settings.credential.helper = singleton (
          getExe' config.programs.git.package "git-credential-libsecret"
        );
      };

    server-git =
      { lib, ... }:
      let
        inherit (lib.lists) singleton;
      in
      {
        programs.git.settings.credential.helper = singleton "cache --timeout 3600";
        programs.git-credential-oauth.extraFlags = singleton "--device";
      };
  };
}
