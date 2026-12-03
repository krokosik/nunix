{ inputs, ... }:
{
  flake.modules.homeManager.browse =
    {
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;
      browse = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode-browse;
    in
    {
      # Agents drive Brave through the browse extension, paired once with
      # `browse pair`. The package already disables self-updates.
      home.packages = singleton browse;

      programs.mcp.servers.browse = {
        command = getExe browse;
        args = singleton "mcp";
      };
    };
}
