# Literature search over the Obsidian vault: the local `lit` CLI and its agent
# skill. Only the library host (nunix.litsearch.libraryHost, set in
# services/litsearch.nix) converts papers to `<vault>/.litsearch/md`; the other
# desktops get the read-only client: `lit pdf` with OCR, but no `convert` and no vault writes.
{ config, inputs, ... }:
let
  inherit (config.flake.nunix.litsearch) libraryHost;
in
{
  config.flake.modules.homeManager.litsearch =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      system = pkgs.stdenv.hostPlatform.system;
      toml = pkgs.formats.toml { };
      litsearch = inputs.litsearch.packages.${system};
      # One `lit` per host: the full build on the library host, the client elsewhere.
      package =
        if osConfig.networking.hostName == libraryHost then
          litsearch.default
        else
          litsearch.litsearch-client;
    in
    {
      home.packages = singleton package;

      xdg.configFile."lit/config.toml".source = toml.generate "lit-config.toml" {
        vault = "${config.xdg.userDirs.documents}/vault";
      };

      nunix.agentSkills.sources.litsearch = litsearch.skill;
    };
}
