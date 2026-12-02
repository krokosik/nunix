# Hindsight's coding-agent client: hook scripts, a stdio MCP server, an
# opencode plugin and skills. The npm tarball bundles every dependency into
# dist/, so it needs no build.
{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  inherit (lib.attrsets) attrValues;
  inherit (lib.lists) concatMap;
  inherit (lib.strings) escapeShellArgs;
in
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

  # The layout and environment that modules wiring the client rely on.
  passthru = {
    # Harness id in nunix.agentHooks -> prefix of its hook scripts. Each
    # harness stamps its id on what it stores.
    harnessScripts = {
      claude-code = "claude";
      codex = "codex";
    };

    # Hook event -> script suffix and timeout in seconds.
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

    # Variables the client reads: config path, fallback routing, and every
    # path it writes at runtime (the npx installer's paths and the auto-update
    # staging dir aside). HINDSIGHT_MCP_HARNESS names the harness running the
    # MCP server, which refuses to start without it.
    envVars = [
      "HINDSIGHT_CONFIG"
      "HINDSIGHT_SERVER_MODE"
      "HINDSIGHT_API_URL"
      "HINDSIGHT_LOG_FILE"
      "HINDSIGHT_DIAG_FILE"
      "HINDSIGHT_USAGE_FILE"
      "HINDSIGHT_MCP_HARNESS"
    ];
  };

  # A version bump that renames a script or a variable would break hooks or,
  # worse, silently change where the client sends data, so fail the build.
  doInstallCheck = true;
  installCheckPhase =
    let
      inherit (finalAttrs.passthru)
        envVars
        harnessScripts
        hookEvents
        hookScript
        ;
      requiredFiles = [
        "dist/mcp-server.js"
        # opencode v1 and v2 plugin entry points.
        "dist/index.js"
        "index.js"
        "skill/hindsight-coding-agent/SKILL.md"
      ]
      ++ concatMap (prefix: map (hookScript prefix) (attrValues hookEvents)) (attrValues harnessScripts);
    in
    /* bash */ ''
      runHook preInstallCheck
      for file in ${escapeShellArgs requiredFiles}; do
        if [ ! -f "$out/$file" ]; then
          echo "hindsight-coding-agents: missing $file" >&2
          exit 1
        fi
      done
      for name in ${escapeShellArgs envVars}; do
        if ! grep --quiet --recursive --fixed-strings "$name" "$out/dist"; then
          echo "hindsight-coding-agents: no longer reads $name" >&2
          exit 1
        fi
      done
      runHook postInstallCheck
    '';

  meta = {
    description = "Hindsight long-term memory for coding agents";
    homepage = "https://github.com/vectorize-io/hindsight/tree/main/hindsight-integrations/coding-agents";
  };
})
