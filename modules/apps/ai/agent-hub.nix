# Agent hub: one always-on desktop runs the agent servers, so sessions live in
# one place and every other desktop (or the phone) attaches to them instead of
# syncing session stores. Setting `nunix.agentHub.host` gives that host:
#   - Claude Code Remote Control (claude.ai/code and the Claude app),
#   - `opencode serve` and `codex app-server` on its Tailscale address,
#   - the deja session-history exchange with every desktop that registers
#     itself with `nunix.agentPeers.<host> = { }`.
# The other desktops get `oc-hub` and `cx-hub`, which attach to those servers.
{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (lib.attrsets) attrNames;
  inherit (lib.lists) filter singleton;
  inherit (lib.modules) mkIf;
  inherit (lib.options) mkOption;
  inherit (lib.types)
    attrsOf
    nullOr
    port
    str
    submodule
    ;

  flakeConfig = config;
  hub = config.nunix.agentHub;
  secretsFile = "${inputs.my-secrets}/desktop/home.yaml";

  # A command run with one secret exported from a sops file.
  withSecret =
    pkgs: name: variable: secret: command:
    pkgs.writeShellApplication {
      inherit name;
      text = /* bash */ ''
        ${variable}=$(< ${secret})
        export ${variable}
        exec ${command} "$@"
      '';
    };

  # Both sides read the same shared secrets.
  hubSecrets = {
    desktop_agent_hub_opencode_password = {
      sopsFile = secretsFile;
      key = "agent_hub_opencode_password";
    };
    desktop_agent_hub_codex_token = {
      sopsFile = secretsFile;
      key = "agent_hub_codex_token";
    };
  };
in
{
  options.nunix.agentPeers = mkOption {
    type = attrsOf (submodule { });
    default = { };
    description = "Desktops, by inventory name, whose agent session history the hub exchanges with deja.";
  };

  options.nunix.agentHub = mkOption {
    type = nullOr (submodule {
      options = {
        host = mkOption {
          type = str;
          description = "Inventory name of the always-on desktop that runs the agent servers.";
        };
        opencodePort = mkOption {
          type = port;
          default = 4096;
          description = "Port of `opencode serve`, at the hub's Tailscale address.";
        };
        codexPort = mkOption {
          type = port;
          default = 4097;
          description = "Port of `codex app-server`, at the hub's Tailscale address.";
        };
      };
    });
    default = null;
    description = "The desktop that hosts agent sessions for the fleet, if any.";
  };

  config = {
    flake.modules.homeManager = {
      agent-hub =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          inherit (lib.hm.dag) entryAfter;
          inherit (lib.meta) getExe getExe';
          inherit (lib.strings) concatStringsSep escapeShellArg;

          address = flakeConfig.nunix.hosts.${hub.host}.tailscale.ipv4;
          inherit (config.sops) secrets;

          # User services start without the login shell's environment.
          agentEnvironment = [
            "PATH=${
              concatStringsSep ":" [
                "${config.home.homeDirectory}/.local/bin"
                "${config.home.profileDirectory}/bin"
                "/etc/profiles/per-user/${config.home.username}/bin"
                "/run/wrappers/bin"
                "/run/current-system/sw/bin"
              ]
            }"
            "CLAUDE_CONFIG_DIR=${config.programs.claude-code.configDir}"
            "CODEX_HOME=${config.home.sessionVariables.CODEX_HOME}"
          ];

          # The Tailscale address may not exist yet at login; retry until it does.
          agentService = description: command: {
            Unit = {
              Description = description;
              After = singleton "network-online.target";
            };
            Service = {
              ExecStart = command;
              Environment = agentEnvironment;
              WorkingDirectory = "${config.home.homeDirectory}/work";
              Restart = "always";
              RestartSec = 15;
            };
            Install.WantedBy = singleton "default.target";
          };
        in
        {
          sops.secrets = hubSecrets;

          # Remote Control asks once whether to enable it and fails without a
          # terminal to answer; record the answer in Claude's mutable state.
          home.activation.claudeRemoteDialog = entryAfter (singleton "writeBoundary") /* bash */ ''
            claudeJson=${escapeShellArg "${config.programs.claude-code.configDir}/.claude.json"}
            claudeCurrent='{}'
            [[ -e $claudeJson ]] && claudeCurrent=$(< "$claudeJson")
            if ! ${getExe pkgs.jq} --exit-status '.remoteDialogSeen == true' <<< "$claudeCurrent" > /dev/null && [[ ! -v DRY_RUN ]]; then
              claudeTemporary=$(${getExe' pkgs.coreutils "mktemp"} "$claudeJson.XXXXXX")
              ${getExe pkgs.jq} '.remoteDialogSeen = true' <<< "$claudeCurrent" > "$claudeTemporary"
              ${getExe' pkgs.coreutils "chmod"} 600 "$claudeTemporary"
              ${getExe' pkgs.coreutils "mv"} "$claudeTemporary" "$claudeJson"
            fi
          '';

          # Peers may use another account name than this host.
          nunix.sessionSearch.syncPeers = map (peer: "${flakeConfig.nunix.hosts.${peer}.user}@${peer}") (
            filter (peer: peer != hub.host) (attrNames flakeConfig.nunix.agentPeers)
          );

          systemd.user.services = {
            # Exits after about ten minutes without network, hence Restart=always.
            claude-remote-control = agentService "Claude Code Remote Control" "${getExe config.programs.claude-code.finalPackage} remote-control --name ${hub.host}";

            # opencode refuses a non-loopback listener without a password.
            opencode-serve = agentService "opencode server for other desktops" (
              getExe (
                withSecret pkgs "opencode-serve" "OPENCODE_PASSWORD"
                  secrets.desktop_agent_hub_opencode_password.path
                  "${getExe config.programs.opencode.package} serve --hostname ${address} --port ${toString hub.opencodePort}"
              )
            );

            codex-app-server = agentService "Codex app server for other desktops" "${getExe config.programs.codex.package} app-server --listen ws://${address}:${toString hub.codexPort} --ws-auth capability-token --ws-token-file ${secrets.desktop_agent_hub_codex_token.path}";
          };
        };

      agent-hub-client =
        {
          config,
          lib,
          osConfig,
          pkgs,
          ...
        }:
        let
          inherit (lib.meta) getExe;

          address = flakeConfig.nunix.hosts.${hub.host}.tailscale.ipv4;
          inherit (config.sops) secrets;
        in
        mkIf (hub != null && osConfig.networking.hostName != hub.host) {
          sops.secrets = hubSecrets;

          home.packages = [
            (withSecret pkgs "oc-hub" "OPENCODE_PASSWORD" secrets.desktop_agent_hub_opencode_password.path
              "${getExe config.programs.opencode.package} --server http://${address}:${toString hub.opencodePort}"
            )
            (withSecret pkgs "cx-hub" "CODEX_REMOTE_TOKEN" secrets.desktop_agent_hub_codex_token.path
              "${getExe config.programs.codex.package} --remote ws://${address}:${toString hub.codexPort} --remote-auth-token-env CODEX_REMOTE_TOKEN"
            )
          ];
        };
    };

    # Contributed to the hub host only. Linger keeps the servers running without
    # a login session.
    flake.modules.nixos = mkIf (hub != null) {
      ${hub.host} =
        { config, ... }:
        {
          users.users.${config.nunix.self.user}.linger = true;
          home-manager.users.${config.nunix.self.user}.imports =
            singleton flakeConfig.flake.modules.homeManager.agent-hub;
        };
    };
  };
}
