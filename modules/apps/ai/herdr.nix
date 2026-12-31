# herdr: a terminal multiplexer that knows about agents. It shows whether each
# agent pane is working, blocked or idle, resumes agent sessions after a
# restart, and attaches to another machine's panes (`herdr --remote <host>`),
# also from a phone's SSH client in its narrow single-column layout.
#
# `herdr integration install` would write hook scripts and plugins into each
# harness's config. The build runs it against a scratch home instead, keeps the
# scripts and plugins, and declares their registration here, so they follow the
# pinned herdr version.
# Needs nunix.agentHooks, which slop imports; both come through private-common.
{ inputs, config, ... }:
{
  flake.modules.homeManager.herdr =
    {
      lib,
      pkgs,
      osConfig,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;
      inherit (lib.attrsets) attrNames;
      inherit (lib.lists) head;

      workstations = attrNames config.nunix.workstations;
      workstation = if workstations == [ ] then null else head workstations;

      inherit (inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}) herdr;

      integrations =
        pkgs.runCommand "herdr-integrations-${herdr.version}" { nativeBuildInputs = singleton herdr; }
          /* bash */ ''
            # herdr finds opencode's config under $HOME/.config, ignoring XDG_CONFIG_HOME.
            export HOME=$TMPDIR/home CLAUDE_CONFIG_DIR=$out/claude CODEX_HOME=$out/codex
            mkdir --parents "$HOME/.config/opencode" "$CLAUDE_CONFIG_DIR" "$CODEX_HOME"
            for agent in claude codex opencode; do
              herdr integration install "$agent"
            done
            # Registrations are declared in Nix; keep only the scripts and plugins.
            rm --force "$out"/claude/settings.json "$out"/codex/{hooks.json,config.toml} \
              "$HOME"/.config/opencode/{tui.jsonc,cli.json}
            cp --recursive "$HOME/.config/opencode" "$out/opencode"
          '';

      runScript = script: "${getExe pkgs.bash} ${integrations}/${script} session";
    in
    {
      home.packages = singleton herdr;

      home.shellAliases = {
        h = getExe herdr;
        hr =
          if workstation == null || workstation == osConfig.networking.hostName then
            getExe herdr
          else
            "${getExe pkgs.openssh} -t ${config.nunix.hosts.${workstation}.user}@${
              config.nunix.hosts.${workstation}.tailscale.ipv4
            } herdr";
      };

      # Claude Code gets herdr's matcher, Codex registers the hook without one.
      nunix.agentHooks.herdr.SessionStart = [
        {
          matcher = "^(startup|resume|clear|compact|fork)$";
          timeout = 10;
          command.claude-code = runScript "claude/hooks/herdr-agent-state.sh";
        }
        {
          timeout = 10;
          command.codex = runScript "codex/herdr-agent-state.sh";
        }
      ];

      # The agent-state plugin is loaded from the plugins directory; the TUI
      # plugin is a directory that opencode 2 resolves through cli.json.
      xdg.configFile."opencode/plugins/herdr-agent-state.js".source =
        "${integrations}/opencode/plugins/herdr-agent-state.js";

      programs.opencode.cli.plugins = singleton "${integrations}/opencode/herdr-opencode";
    };
}
