{ inputs, ... }:
{
  flake.modules.homeManager.agent-skill-packages =
    {
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs;
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkMerge;
      packageSkills = pkgs.callPackage ../../../ai/package-skills.nix {
        # The hook is not available in our stable nixpkgs pin yet.
        inherit (inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system})
          installAgentSkills
          ;
      };
      collections = [
        {
          pname = "nunix";
          src = ../../../ai/skills;
          names = singleton "deslopify";
        }
        {
          pname = "context7-skills";
          src = "${inputs.context7-skills}/skills";
          names = singleton "context7-cli";
        }
        # patent-drawing needs schematic-figure linked next to it.
        {
          pname = "schematic-figure";
          src = "${inputs.schematic-figure}/.claude/skills";
          names = [
            "schematic-figure"
            "patent-drawing"
          ];
        }
        {
          pname = "obsidian-skills";
          src = "${inputs.obsidian-skills}/plugins/obsidian/skills";
          names = [
            "defuddle"
            "json-canvas"
            "knap"
            "obsidian-bases"
            "obsidian-cli"
            "obsidian-headless"
            "obsidian-markdown"
          ];
        }
        # This list omits Anthropic-branded skills, claude-api (built into Claude
        # Code), and the always-on nudges (academy-guide, discernment-nudge).
        {
          pname = "anthropic-skills";
          src = "${inputs.anthropic-skills}/skills";
          names = [
            "algorithmic-art"
            "canvas-design"
            "doc-coauthoring"
            "docx"
            "frontend-design"
            "mcp-builder"
            "pdf"
            "pptx"
            "skill-creator"
            "theme-factory"
            "web-artifacts-builder"
            "webapp-testing"
            "xlsx"
          ];
        }
        {
          pname = "tutor-skills";
          src = "${inputs.tutor-skills}/skills";
          names = [
            "tutor"
            "tutor-setup"
          ];
        }
        {
          pname = "janestreet";
          src = inputs.janestreet-skills;
          names = singleton "socratic-tutor";
        }
        {
          pname = "zotero-mcp";
          src = "${inputs.zotero-mcp}/src/zotero_mcp/skills";
          names = singleton "zotero-cli";
        }
        {
          pname = "grafana";
          src = "${inputs.grafana-skills}/skills/grafana-core";
          names = singleton "dashboarding";
        }
        {
          pname = "mattstruble";
          src = "${inputs.mattstruble-skills}";
          names = [
            "nix"
            "nix-packaging"
            "nix-dendritic"
          ];
        }
        {
          pname = "omegaice-skills";
          src = "${inputs.omegaice-dotfiles}/.claude/skills";
          names = singleton "using-flake-parts";
        }
      ];
    in
    {
      imports = singleton inputs.self.modules.homeManager.agent-skills;

      nunix.agentSkills.sources = mkMerge (
        map (
          collection:
          let
            package = packageSkills collection;
          in
          genAttrs collection.names (name: "${package}/share/skills/${collection.pname}/${name}")
        ) collections
      );
    };
}
