# Literature search over the Obsidian vault: the local `lit` CLI and its agent
# skill. Conversion to `<vault>/.litsearch/md` runs on demand (`lit convert`).
{ inputs, ... }:
{
  config.flake.modules.homeManager.litsearch =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      system = pkgs.stdenv.hostPlatform.system;
      toml = pkgs.formats.toml { };
    in
    {
      home.packages = singleton inputs.litsearch.packages.${system}.default;

      xdg.configFile."lit/config.toml".source = toml.generate "lit-config.toml" {
        vault = "${config.xdg.userDirs.documents}/vault";
      };

      nunix.agentSkills.sources.litsearch = inputs.litsearch.packages.${system}.skill;
    };
}
