# Hindsight agent memory. The database and the tailnet route live on the
# database host (hindsight-server), the API runs on the GPU host
# (hindsight-worker), and hindsight is the coding-agent client. Keeping the
# banks in the osiris cluster puts them under the nightly postgresqlBackup
# dumps.
{ config, inputs, ... }:
let
  hindsight = {
    # Inventory host that runs the API, next to its GPU for embeddings.
    host = "lindbladian";
    # Ports at the API host's Tailscale address: API and web UI.
    port = 8888;
    controlPlanePort = 9999;
    # Inventory host whose PostgreSQL (with backups) stores the memory banks.
    databaseHost = "osiris";
    # PostgreSQL database and role on the database host.
    database = "hindsight";
  };
in
{
  config.flake.nunix.hindsight = {
    inherit (hindsight) host databaseHost;
  };

  # Database, Traefik route and authentik app; imported by the database host.
  config.flake.modules.nixos.hindsight-server =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkOverride;
      inherit (config.nunix) hosts;
      db = config.mkPostgresServices.hindsight.dbName;
      apiAddress = hosts.${hindsight.host}.tailscale;
    in
    {
      # The API host and the secrets script find the database through
      # hindsight.databaseHost, so it must name the host that imports this.
      assertions = singleton {
        assertion = hindsight.databaseHost == config.networking.hostName;
        message = "hindsight.databaseHost must be ${config.networking.hostName}, which holds the Hindsight database.";
      };

      # No local consumer unit: the role password is set once PostgreSQL is up.
      mkPostgresServices.hindsight = {
        dbName = hindsight.database;
        consumerService = singleton "multi-user.target";
        extraCommands = singleton "CREATE EXTENSION IF NOT EXISTS vector;";
      };

      services.postgresql = {
        extensions = ps: singleton ps.pgvector;

        # Same priority as the base rules in postgresql.nix, so the lines merge
        # instead of one block replacing the other. Only the API host may reach
        # this database over the tailnet; WireGuard encrypts the transport.
        authentication = mkOverride 10 /* conf */ ''
          host  ${db} ${db} ${apiAddress.ipv4}/32   scram-sha-256
          host  ${db} ${db} ${apiAddress.ipv6}/128  scram-sha-256
        '';
      };

      mkTraefikServices = {
        # Agents authenticate with the API key, so no browser login here.
        hindsight = {
          host = apiAddress.ipv4;
          inherit (hindsight) port;
          chain = singleton "chain-tailscale";
        };

        # The web UI holds the API key server-side, so authentik gates it.
        hindsight-ui = {
          host = apiAddress.ipv4;
          port = hindsight.controlPlanePort;
          chain = [
            "chain-tailscale"
            "chain-authentik"
          ];
        };
      };

      mkAuthentik.forwardAuthApps.hindsight-ui = {
        displayName = "Hindsight";
        accessGroup = "admins";
        displayGroup = "Infrastructure";
        iconUrl = "https://raw.githubusercontent.com/vectorize-io/hindsight/v1.3.0/hindsight-control-plane/public/icon-512.png";
      };
    };

  # API, worker, watchdog and web UI on the GPU host.
  config.flake.modules.nixos.hindsight-worker =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe getExe';
      inherit (config.nunix) hosts;
      llmAgents = inputs.llm-agents;
      system = pkgs.stdenv.hostPlatform.system;
      packages = pkgs.callPackage ./_hindsight/server.nix { inherit llmAgents; };
      address = hosts.${hindsight.host}.tailscale.ipv4;
      apiUrl = "http://${address}:${toString hindsight.port}";
      systemctl = getExe' config.systemd.package "systemctl";
      curl = getExe pkgs.curl;

      # Shared by every service binding the tailnet address.
      unitBase = {
        after = [
          "network-online.target"
          "tailscaled.service"
        ];
        wants = [
          "network-online.target"
          "tailscaled.service"
        ];
        wantedBy = singleton "multi-user.target";
      };

      serviceBase = {
        DynamicUser = true;
        Slice = config.systemd.slices.hindsight.name;
        # The tailnet address may appear only after tailscaled settles.
        Restart = "on-failure";
        RestartSec = 10;

        # HARDENING
        # No PrivateDevices here, so the decision server keeps /dev/nvidia*.
        CapabilityBoundingSet = "";
        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        UMask = "0077";
      };

      # The API and the worker both embed, rerank, call the LLM and ask the
      # decision model.
      engineUnit = unitBase // {
        after = unitBase.after ++ singleton config.systemd.services.hindsight-decision.name;
        wants = unitBase.wants ++ singleton config.systemd.services.hindsight-decision.name;
        # The claude-code provider drives the `claude` CLI through the Agent SDK.
        path = singleton llmAgents.packages.${system}.claude-code;
      };

      engineEnvironment = {
        HINDSIGHT_API_LLM_PROVIDER = "claude-code";
        HINDSIGHT_API_LLM_MODEL = "claude-haiku-5-5";
        HINDSIGHT_API_EMBEDDINGS_PROVIDER = "local";
        HINDSIGHT_API_EMBEDDINGS_LOCAL_MODEL = "hindsight-ai/hs-embed-1";
        HINDSIGHT_API_RERANKER_PROVIDER = "local";
        HINDSIGHT_API_RERANKER_LOCAL_MODEL = "hindsight-ai/hs-rerank-1";
        # Both run a 13-15M-parameter transformer, cheap on the CPU. On the GPU
        # each process held about 1 GB (CUDA context and cached allocations),
        # which left whisper-server too little to start. The GPU stays for the
        # decision model.
        HINDSIGHT_API_EMBEDDINGS_LOCAL_FORCE_CPU = "true";
        HINDSIGHT_API_RERANKER_LOCAL_FORCE_CPU = "true";
        # Upstream sizes every native pool to all cores and runs several calls at
        # once; on a desktop that competes with interactive work.
        OMP_NUM_THREADS = "4";
        HINDSIGHT_API_EMBEDDINGS_LOCAL_MAX_CONCURRENT = "1";
        HINDSIGHT_API_RERANKER_LOCAL_MAX_CONCURRENT = "1";
        # The local decision server speaks the same System One API as Hindsight
        # Inference. It listens on loopback without a key, because its CLI takes
        # the key only as an argument, which every local user could read; the
        # client refuses an empty key, hence the placeholder.
        HINDSIGHT_API_DECISION_MODEL_PROVIDER = "hindsight";
        HINDSIGHT_API_DECISION_MODEL_BASE_URL = "http://127.0.0.1:8890";
        HINDSIGHT_API_DECISION_MODEL_API_KEY = "local";
        HINDSIGHT_API_DECISION_MODEL_MAX_CONCURRENT = "1";
        HINDSIGHT_API_TENANT_EXTENSION = "hindsight_api.extensions.builtin.tenant:ApiKeyTenantExtension";
        # Models download here on first start.
        HF_HOME = "/var/lib/hindsight/huggingface";
        HOME = "/var/lib/hindsight";
      };

      # Units naming the same dynamic user share its UID, so both may own the
      # state directory and its model cache.
      engineService = serviceBase // {
        User = "hindsight";
        Group = "hindsight";
        EnvironmentFile = config.sops.templates."hindsight.env".path;
        StateDirectory = "hindsight";
        # Their models run on the CPU, so they need no GPU device nodes.
        PrivateDevices = true;
      };

    in
    {
      # Clients and Traefik find the API through nunix.hindsight.host, so it
      # must name the host that enables this.
      assertions = singleton {
        assertion = hindsight.host == config.networking.hostName;
        message = "nunix.hindsight.host must be ${config.networking.hostName}, which runs the Hindsight API.";
      };

      sops = {
        secrets = {
          # Same value as on the database host, where it sets the role password.
          hindsight_db_password.key = "hindsight/db_password";
          # Bearer key every client sends; the tailnet alone also reaches
          # devices outside this flake.
          hindsight_api_key.key = "hindsight/api_key";
          # From `claude setup-token`: the claude-code provider bills extraction
          # and reflection to the Claude subscription.
          hindsight_claude_token.key = "hindsight/claude_token";
        };

        templates = {
          "hindsight.env" = {
            content = /* bash */ ''
              HINDSIGHT_API_DATABASE_URL=postgresql://${hindsight.database}:${config.sops.placeholder.hindsight_db_password}@${
                hosts.${hindsight.databaseHost}.tailscale.ipv4
              }:5432/${hindsight.database}
              HINDSIGHT_API_TENANT_API_KEY=${config.sops.placeholder.hindsight_api_key}
              HINDSIGHT_API_LLM_API_KEY=${config.sops.placeholder.hindsight_claude_token}
            '';
            restartUnits = [
              config.systemd.services.hindsight.name
              config.systemd.services.hindsight-worker.name
            ];
          };

          # The UI calls the API server-side, so the key never reaches the browser.
          "hindsight-control-plane.env" = {
            content = /* bash */ ''
              HINDSIGHT_CP_DATAPLANE_API_KEY=${config.sops.placeholder.hindsight_api_key}
            '';
            restartUnits = singleton config.systemd.services.hindsight-control-plane.name;
          };
        };
      };

      systemd = {
        # Every Hindsight service shares one CPU budget, below interactive work.
        slices.hindsight = {
          description = "Hindsight agent memory";
          sliceConfig = {
            CPUWeight = 50;
            CPUQuota = "400%";
          };
        };

        services = {
          hindsight = engineUnit // {
            description = "Hindsight agent memory API";

            environment = engineEnvironment // {
              HINDSIGHT_API_HOST = address;
              HINDSIGHT_API_PORT = toString hindsight.port;
              # The worker runs as hindsight-worker.service, where its stalls
              # are visible and restartable.
              HINDSIGHT_API_WORKER_ENABLED = "false";
            };

            serviceConfig = engineService // {
              ExecStart = getExe packages.hindsight;
            };
          };

          # Extraction, consolidation and page refreshes. Upstream runs this
          # inside the API by default, where a hung poll loop is invisible: after
          # the database host restarted PostgreSQL, it stalled for a day while
          # the API kept accepting retains and reporting healthy.
          hindsight-worker = engineUnit // {
            description = "Hindsight agent memory worker";
            after = engineUnit.after ++ singleton config.systemd.services.hindsight.name;

            environment = engineEnvironment // {
              HINDSIGHT_API_WORKER_HTTP_PORT = "8889";
              HINDSIGHT_API_WORKER_MAX_SLOTS = "2";
            };

            serviceConfig = engineService // {
              # The worker skips migrations and the API runs them before it
              # serves, so a healthy API means a current schema. `after` alone
              # only orders the starts.
              ExecStartPre = "${curl} --fail --silent --output /dev/null --max-time 5 --retry 60 --retry-delay 2 --retry-connrefused --retry-all-errors ${apiUrl}/health";
              TimeoutStartSec = "5min";
              # Its health endpoint is only for the watchdog below.
              ExecStart = "${getExe' packages.hindsight "hindsight-worker"} --http-host 127.0.0.1";
            };
          };

          # Upstream reports poll progress but never restarts on it, because a
          # stall under database load clears by itself. Here long stalls have
          # been hangs, so restart the worker (not the API) after repeated failed
          # probes: a stale poll, no first poll, or no valid answer at all.
          hindsight-worker-watchdog = {
            description = "Restart a stalled Hindsight worker";
            serviceConfig = {
              Type = "oneshot";
              # The failure count persists between timer runs.
              RuntimeDirectory = "hindsight-worker-watchdog";
              RuntimeDirectoryPreserve = true;
              NoNewPrivileges = true;
              PrivateTmp = true;
              ProtectHome = true;
              ProtectSystem = "strict";
              RestrictAddressFamilies = [
                "AF_INET"
                "AF_UNIX"
              ];
            };
            script = /* bash */ ''
              state="$RUNTIME_DIRECTORY/failures"
              worker=${config.systemd.services.hindsight-worker.name}

              # A worker that is not running is Restart='s business.
              if [ "$(${systemctl} show "$worker" --property ActiveState --value)" != active ]; then
                echo 0 > "$state"
                exit 0
              fi
              since=$(${systemctl} show "$worker" --property ActiveEnterTimestamp --value)
              if [ $(( $(date +%s) - $(date --date "$since" +%s) )) -lt 300 ]; then
                exit 0
              fi

              age=$(${curl} --fail --silent --max-time 5 http://127.0.0.1:8889/health/live \
                | ${getExe pkgs.jq} --raw-output '.seconds_since_last_poll // "none"') || age=""
              case "$age" in
                "" | none | *[!0-9.]*) ;;
                *)
                  if [ "''${age%.*}" -le 600 ]; then
                    echo 0 > "$state"
                    exit 0
                  fi
                  ;;
              esac

              failures=$(( $(cat "$state" 2>/dev/null || echo 0) + 1 ))
              echo "$failures" > "$state"
              echo "worker probe failed ($failures/3): ''${age:-no valid answer}"
              if [ "$failures" -ge 3 ]; then
                echo "restarting $worker"
                ${systemctl} restart "$worker"
                echo 0 > "$state"
              fi
            '';
          };

          # The decision model on the GPU, through the Transformers engine; vLLM
          # would add a second CUDA stack for a 0.8B model.
          hindsight-decision = {
            description = "Hindsight decision model (hs-decide-1-flash)";
            after = singleton "network-online.target";
            wants = singleton "network-online.target";
            wantedBy = singleton "multi-user.target";

            environment = {
              # The weights download here on first start.
              HF_HOME = "/var/lib/hindsight-decision/huggingface";
              HOME = "/var/lib/hindsight-decision";
              OMP_NUM_THREADS = "4";
              # Grow and return GPU memory in segments rather than keeping every
              # peak-sized block cached.
              PYTORCH_CUDA_ALLOC_CONF = "expandable_segments:True";
            };

            serviceConfig = serviceBase // {
              ExecStart = "${getExe packages.decision} serve hindsight-ai/hs-decide-1-flash --engine transformers --revision ${packages.decision.modelRevision} --host 127.0.0.1 --port 8890 --max-request-tokens 16384";
              StateDirectory = "hindsight-decision";
            };
          };

          # Web UI, reached through Traefik and authentik on the database host.
          # No HINDSIGHT_CP_ACCESS_KEY: authentik is the login.
          hindsight-control-plane = unitBase // {
            description = "Hindsight web UI";
            after = unitBase.after ++ singleton config.systemd.services.hindsight.name;

            environment = {
              HOSTNAME = address;
              PORT = toString hindsight.controlPlanePort;
              # Straight to the API on this host, not round the tailnet via Traefik.
              HINDSIGHT_CP_DATAPLANE_API_URL = apiUrl;
              NEXT_TELEMETRY_DISABLED = "1";
            };

            serviceConfig = serviceBase // {
              ExecStart = getExe llmAgents.packages.${system}.hindsight-control-plane;
              EnvironmentFile = config.sops.templates."hindsight-control-plane.env".path;
              PrivateDevices = true;
            };
          };
        };

        timers.hindsight-worker-watchdog = {
          wantedBy = singleton "timers.target";
          timerConfig = {
            OnBootSec = "10min";
            OnUnitActiveSec = "2min";
          };
        };
      };
    };

  # Coding-agent hooks and MCP server against the shared API.
  config.flake.modules.homeManager.hindsight =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      hindsightUrl = "https://hindsight.${config.constants.privateDomain}";
      inherit (lib.attrsets)
        attrNames
        mapAttrs
        mapAttrs'
        mapAttrsToList
        nameValuePair
        ;
      inherit (lib.generators) toJSON;
      inherit (lib.lists) all elem singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.strings)
        concatStringsSep
        escapeShellArg
        ;

      codingAgents = pkgs.callPackage ./_hindsight/coding-agents.nix { };
      inherit (codingAgents.passthru) harnessScripts hookEvents hookScript;

      # Everything the client writes would otherwise land in ~/.hindsight. The
      # path variables cover all of it at runtime (the installer's own paths and
      # the auto-update staging dir are never used here).
      clientEnv = {
        HINDSIGHT_CONFIG = config.sops.templates."hindsight-coding-agent.json".path;
        # The client applies the config file over these, so they only matter if it
        # is missing: requests then fail auth against our server instead of going
        # to Hindsight Cloud. The token stays in the file, never in the environment.
        HINDSIGHT_SERVER_MODE = "self-hosted";
        HINDSIGHT_API_URL = hindsightUrl;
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
      assertions = singleton {
        assertion = all (name: elem name codingAgents.passthru.envVars) (attrNames clientEnv);
        message = "hindsight: client environment contains an unchecked variable.";
      };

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
            apiUrl = hindsightUrl;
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
    };
}
