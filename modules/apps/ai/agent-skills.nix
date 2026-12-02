{
  flake.modules.homeManager.agent-skills = {
    key = "nunix/agent-skills";
    imports = [
      (
        { config, lib, ... }:
        let
          inherit (lib.attrsets) listToAttrs mapAttrsToList nameValuePair;
          inherit (lib.lists) concatMap optional;
          inherit (lib.options) mkOption;
          inherit (lib.types) attrsOf path;
        in
        {
          options.nunix.agentSkills.sources = mkOption {
            type = attrsOf path;
            default = { };
            description = "Selected skill directories, keyed by the name exposed to each enabled agent.";
          };

          # Link entire directories without inspecting package outputs during evaluation.
          # Keep agent skill roots writable so plugins and unmanaged skills can coexist.
          config.home.file = listToAttrs (
            concatMap
              (
                directory:
                mapAttrsToList (
                  name: source: nameValuePair "${directory}/${name}" { inherit source; }
                ) config.nunix.agentSkills.sources
              )
              (
                optional config.programs.claude-code.enable "${config.programs.claude-code.configDir}/skills"
                ++ optional config.programs.codex.enable "${config.home.sessionVariables.CODEX_HOME}/skills"
                ++ optional config.programs.opencode.enable "${config.xdg.configHome}/opencode/skills"
              )
          );
        }

      )
    ];
  };
}
