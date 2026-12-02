# The primary user's Home Manager config on every host: identity, git, AI-agent
# skills, hooks and MCP servers.
{
  flake.modules.homeManager.private-common =
    { inputs, ... }:
    {
      imports = with inputs.self.modules.homeManager; [
        home-base
        git
        agent-skill-packages
        slop
        mcp
      ];
    };
}
