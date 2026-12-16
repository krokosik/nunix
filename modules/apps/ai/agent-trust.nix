# Workspace trust for every harness, so agents (and the hub's services, which
# start in ~/work without anyone to answer a trust dialog) can run anywhere under
# the trusted roots.
#   - Claude Code: a trusted folder covers every folder below it, so one
#     `hasTrustDialogAccepted` record per root in .claude.json is enough. Claude
#     rewrites that file at runtime, so the key is merged in, not managed.
#   - Codex: trust is looked up by exact path (the directory, its project root
#     and its git root), never inherited from a parent. Each root and every git
#     repository below it get a table in the writable config.toml, re-added at
#     every activation after slop reinstalls that file. Repositories cloned later
#     are covered from the next switch on; until then Codex asks once.
#   - opencode has no workspace trust.
{
  flake.modules.homeManager.agent-trust =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.hm.dag) entryAfter;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.options) mkOption;
      inherit (lib.strings) escapeShellArg escapeShellArgs;
      inherit (lib.types) listOf str;

      cfg = config.nunix.agentTrust;

      coreutils = name: getExe' pkgs.coreutils name;
      claudeJson = "${config.programs.claude-code.configDir}/.claude.json";
      codexConfig = "${config.home.sessionVariables.CODEX_HOME}/config.toml";
    in
    {
      options.nunix.agentTrust.roots = mkOption {
        type = listOf str;
        default = singleton "${config.home.homeDirectory}/work";
        description = "Directories that every agent harness trusts, with everything below them.";
      };

      config.home.activation.agentTrust = entryAfter (singleton "onFilesChange") /* bash */ ''
        agentTrustRoots=(${escapeShellArgs cfg.roots})

        # CLAUDE CODE
        claudeJson=${escapeShellArg claudeJson}
        claudeCurrent='{}'
        [[ -e $claudeJson ]] && claudeCurrent=$(< "$claudeJson")
        if ! ${getExe pkgs.jq} --exit-status --args \
          '. as $config | all($ARGS.positional[]; $config.projects[.].hasTrustDialogAccepted == true)' \
          "''${agentTrustRoots[@]}" <<< "$claudeCurrent" > /dev/null && [[ ! -v DRY_RUN ]]; then
          claudeTemporary=$(${coreutils "mktemp"} "$claudeJson.XXXXXX")
          ${getExe pkgs.jq} --args \
            'reduce $ARGS.positional[] as $root (.; .projects[$root].hasTrustDialogAccepted = true)' \
            "''${agentTrustRoots[@]}" <<< "$claudeCurrent" > "$claudeTemporary"
          ${coreutils "chmod"} 600 "$claudeTemporary"
          ${coreutils "mv"} "$claudeTemporary" "$claudeJson"
        fi

        # CODEX
        codexConfig=${escapeShellArg codexConfig}
        if [[ -e $codexConfig ]]; then
          codexTables=""
          for root in "''${agentTrustRoots[@]}"; do
            [[ -d $root ]] || continue
            while IFS= read -r dir; do
              # A quote or backslash would need TOML escaping; skip such paths.
              [[ $dir == *[\"\\]* ]] && continue
              table="[projects.\"$dir\"]"
              ${getExe pkgs.gnugrep} --quiet --line-regexp --fixed-strings "$table" "$codexConfig" && continue
              codexTables+=$'\n'"$table"$'\ntrust_level = "trusted"\n'
            done < <(
              printf '%s\n' "$root"
              ${getExe' pkgs.findutils "find"} "$root" -mindepth 2 -maxdepth 3 -name .git -printf '%h\n' | ${coreutils "sort"}
            )
          done
          if [[ -n $codexTables && ! -v DRY_RUN ]]; then
            codexTemporary=$(${coreutils "mktemp"} "$codexConfig.XXXXXX")
            { ${coreutils "cat"} "$codexConfig"; printf '%s' "$codexTables"; } > "$codexTemporary"
            ${coreutils "chmod"} 600 "$codexTemporary"
            ${coreutils "mv"} "$codexTemporary" "$codexConfig"
          fi
        fi
      '';
    };
}
