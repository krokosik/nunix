# The primary user's Home Manager config on every host: identity, git, AI-agent
# skills, hooks and MCP servers.
{ inputs, ... }:
{
  flake.modules.homeManager.private-common =
    { ... }:
    {
      imports = with inputs.self.modules.homeManager; [
        home-base
        git
        agent-skill-packages
        slop
        mcp
        agent-memory
        agent-trust
        session-search
        herdr
      ];
    };
}
