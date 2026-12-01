# Hindsight coding-agent memory: hooks recall project memory into each prompt
# and retain sessions on Stop, against the shared server (nunix.hindsight).
# This declares what upstream's `npx @vectorize-io/hindsight-coding-agents
# install` would write. The installer hardcodes ~/.claude and ~/.codex and
# would not reach the config dirs used here.
{
  config,
  inputs,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  inherit (lib.attrsets)
    attrNames
    attrValues
    mapAttrs
    mapAttrs'
    mapAttrsToList
    nameValuePair
    ;
  inherit (lib.generators) toJSON;
  inherit (lib.lists) concatMap singleton;
  inherit (lib.meta) getExe getExe';
  inherit (lib.strings)
    concatStringsSep
    escapeShellArg
    escapeShellArgs
    ;

  # The npm tarball bundles every dependency into dist/, so it needs no build.
  codingAgents = pkgs.callPackage (
    { stdenvNoCC, fetchurl }:
    stdenvNoCC.mkDerivation (finalAttrs: {
      pname = "hindsight-coding-agents";
      version = "0.9.0";

      src = fetchurl {
        url = "https://registry.npmjs.org/@vectorize-io/hindsight-coding-agents/-/hindsight-coding-agents-${finalAttrs.version}.tgz";
        hash = "sha256-Jwp8OCjqSIO262QUVwqZTQ7Z3l6Y1JMK0bQcHmqbuJ0=";
      };

      installPhase = /* bash */ ''
        runHook preInstall
        cp --recursive . "$out"
        runHook postInstall
      '';

      # This module hardcodes the tarball's layout and the env variables it
      # reads. A version bump that renames either would break hooks or, worse,
      # silently change where the client sends data, so fail the build instead.
      doInstallCheck = true;
      installCheckPhase = /* bash */ ''
        runHook preInstallCheck
        for file in ${escapeShellArgs requiredFiles}; do
          if [ ! -f "$out/$file" ]; then
            echo "hindsight-coding-agents: missing $file" >&2
            exit 1
          fi
        done
        for name in ${escapeShellArgs (attrNames clientEnv ++ singleton "HINDSIGHT_MCP_HARNESS")}; do
          if ! grep --quiet --recursive --fixed-strings "$name" "$out/dist"; then
            echo "hindsight-coding-agents: no longer reads $name" >&2
            exit 1
          fi
        done
        runHook postInstallCheck
      '';
    })
  ) { };

  # The tarball's hook scripts: harness id in nunix.agentHooks -> script
  # prefix, and event -> script suffix and timeout. Each harness stamps its id
  # on what it stores.
  harnessScripts = {
    claude-code = "claude";
    codex = "codex";
  };
  hookEvents = {
    SessionStart = {
      suffix = "-sessionstart-hook";
      timeout = 30;
    };
    UserPromptSubmit = {
      suffix = "-hook";
      timeout = 30;
    };
    Stop = {
      suffix = "-stop-hook";
      timeout = 60;
    };
  };
  hookScript = prefix: { suffix, ... }: "dist/${prefix}${suffix}.js";

  requiredFiles = [
    "dist/mcp-server.js"
    # opencode v1 and v2 plugin entry points.
    "dist/index.js"
    "index.js"
    "skill/hindsight-coding-agent/SKILL.md"
  ]
  ++ concatMap (prefix: map (hookScript prefix) (attrValues hookEvents)) (attrValues harnessScripts);

  # Everything the client writes would otherwise land in ~/.hindsight. The
  # path variables cover all of it at runtime (the installer's own paths and
  # the auto-update staging dir are never used here).
  clientEnv = {
    HINDSIGHT_CONFIG = config.sops.templates."hindsight-coding-agent.json".path;
    # The client applies the config file over these, so they only matter if it
    # is missing: requests then fail auth against our server instead of going
    # to Hindsight Cloud. The token stays in the file, never in the environment.
    HINDSIGHT_SERVER_MODE = "self-hosted";
    HINDSIGHT_API_URL = osConfig.nunix.hindsight.url;
    HINDSIGHT_LOG_FILE = "${config.xdg.stateHome}/hindsight/plugin.log";
    HINDSIGHT_DIAG_FILE = "${config.xdg.stateHome}/hindsight/diag.jsonl";
    HINDSIGHT_USAGE_FILE = "${config.xdg.stateHome}/hindsight/usage.jsonl";
  };

  # Set on every command rather than relying on the session environment: a
  # harness started without it would find no config and fall back to
  # Hindsight Cloud, sending prompt context there.
  node = "${getExe' pkgs.coreutils "env"} ${
    concatStringsSep " " (mapAttrsToList (name: value: "${name}=${escapeShellArg value}") clientEnv)
  } ${getExe pkgs.nodejs}";
  hooksFor =
    harness: prefix:
    mapAttrs (
      _: event:
      singleton {
        inherit (event) timeout;
        command.${harness} = "${node} ${codingAgents}/${hookScript prefix event}";
      }
    ) hookEvents;

  # The MCP server refuses to start without knowing which harness runs it.
  mcpServerFor = harness: {
    command = getExe pkgs.nodejs;
    args = singleton "${codingAgents}/dist/mcp-server.js";
    env = clientEnv // {
      HINDSIGHT_MCP_HARNESS = harness;
    };
  };
in
{
  nunix = {
    agentHooks = mapAttrs' (
      harness: prefix: nameValuePair "hindsight-${prefix}" (hooksFor harness prefix)
    ) harnessScripts;

    # The -setup skill teaches installing and upgrading through npx, which
    # would fight this module, so only the everyday skill is linked.
    agentSkills.sources.hindsight-coding-agent = "${codingAgents}/skill/hindsight-coding-agent";
  };

  sops = {
    secrets.hindsight_api_key.sopsFile = "${inputs.my-secrets}/common/home.yaml";

    templates."hindsight-coding-agent.json" = {
      path = "${config.xdg.configHome}/hindsight/coding-agent.json";
      content = toJSON { } {
        serverMode = "self-hosted";
        apiUrl = osConfig.nunix.hindsight.url;
        apiToken = config.sops.placeholder.hindsight_api_key;
        # Updates come from this module; a store path cannot self-update.
        autoUpdate = false;
        # The survey runs a background `claude -p` per repo on session start,
        # spending subscription quota. Opt in per need.
        codebaseSurvey = false;
        # Recall runs an LLM reflect on the server; Sonnet often needs more
        # than the 15 s default, and the turn then starts without memory.
        reflectTimeoutMs = 45000;
      };
    };
  };

  # opencode loads the client as an in-process plugin, and a manual
  # `hindsight-coding-agents` run reads these too.
  home.sessionVariables = clientEnv;

  programs = {
    claude-code.mcpServers.hindsight = mcpServerFor "claude-code" // {
      type = "stdio";
    };

    codex.settings.mcp_servers.hindsight = mcpServerFor "codex";

    # opencode has no command hooks; the package root is its plugin (v1 loads
    # package.json main, v2 loads index.js) and brings its own tools.
    opencode.settings.plugin = singleton "${codingAgents}";
  };
}
