{
  flake.modules.homeManager.git-common =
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
            # credential.helper is set per role: modules/{desktop,server}/git.nix
          };
        };

        git-credential-oauth.enable = true;
      };
    };
  flake.modules.homeManager.git = {
    programs.git.settings.user = {
      name = "krokosik";
      email = "krokosik@pm.me";
    };
  };
}
