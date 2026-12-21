# Shared agent memory: two capped Markdown stores (MEMORY.md, USER.md) that every
# harness loads as a snapshot at session start and edits through `agent-memory`.
# The syncthing aspect shares only the `log` subdirectory (one operation log per
# machine); the Markdown files are rendered locally from it. Per-harness
# memories (Claude auto-memory, Codex memories) are turned off so that this is
# the only memory.
# Needs nunix.agentHooks, which slop imports; both come through private-common.
{
  flake.modules.homeManager.agent-memory =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.strings) fileContents;
      inherit (lib.options) mkOption;
      inherit (lib.strings) escapeShellArg;
      inherit (lib.types) str;

      cfg = config.nunix.agentMemory;
      skill = ../../../ai/skills/agent-memory/SKILL.md;

      agent-memory = pkgs.callPackage (
        {
          writers,
          makeWrapper,
          symlinkJoin,
        }:
        symlinkJoin {
          name = "agent-memory";
          paths = singleton (
            writers.writePython3Bin "agent-memory" {
              flakeIgnore = singleton "E501";
            } ./_agent-memory.py
          );
          nativeBuildInputs = singleton makeWrapper;
          postBuild = /* bash */ ''
            wrapProgram "$out/bin/agent-memory" --set-default AGENT_MEMORY_DIR ${escapeShellArg cfg.directory} --set AGENT_MEMORY_SYSTEMCTL ${getExe' pkgs.systemd "systemctl"}
          '';
          meta.mainProgram = "agent-memory";
        }
      ) { };
    in
    {
      options.nunix.agentMemory.directory = mkOption {
        type = str;
        default = "${config.xdg.dataHome}/agent-memory";
        description = "Directory holding the rendered MEMORY.md and USER.md and, in `log`, the operation logs shared across machines.";
      };

      config = {
        home.packages = singleton agent-memory;

        nunix.agentInstructions = singleton skill;

        # Claude Code and Codex add the hook's additionalContext to the session.
        nunix.agentHooks.agent-memory.SessionStart = singleton {
          timeout = 10;
          command = {
            claude-code = "${getExe agent-memory} show --hook claude-code";
            codex = "${getExe agent-memory} show --hook codex";
          };
        };

        # Re-render the Markdown views when Syncthing delivers another machine's
        # log, so opencode's instruction files stay current. Also at login.
        systemd.user = {
          services.agent-memory-render = {
            Unit.Description = "Render shared agent memory from the operation logs";
            Service = {
              Type = "oneshot";
              ExecStart = "${getExe agent-memory} render";
            };
            Install.WantedBy = singleton "default.target";
          };

          paths.agent-memory-render = {
            Unit.Description = "Watch the shared agent memory logs";
            Path = {
              PathChanged = "${cfg.directory}/log";
              MakeDirectory = true;
            };
            Install.WantedBy = singleton "paths.target";
          };
        };

        programs = {
          codex.settings.sandbox_workspace_write.writable_roots = singleton cfg.directory;
          claude-code.settings.permissions.additionalDirectories = singleton cfg.directory;
          claude-code.rules.agent-memory = fileContents skill;

          # opencode has no command hooks; it reads instruction files instead.
          opencode.settings.instructions =
            singleton "${skill}"
            ++ map (name: "${cfg.directory}/${name}") [
              "MEMORY.md"
              "USER.md"
            ];

          claude-code.settings.autoMemoryEnabled = false;
          codex.settings.features.memories = false;
        };
      };
    };
}
