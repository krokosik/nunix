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
      inherit (lib.attrsets) genAttrs;
      inherit (lib.lists)
        all
        elem
        singleton
        toList
        ;
      inherit (lib.meta) getExe getExe';
      inherit (lib.strings) getName;
      inherit (config.nunix) hosts;
      llmAgents = inputs.llm-agents;
      system = pkgs.stdenv.hostPlatform.system;

      # numtide's own nixpkgs pin, so everything outside the torch stack matches
      # what they build and cache. torch and the CUDA redistributables are unfree;
      # this instance alone allows them, instead of the fleet-wide allowlist.
      cudaPkgs = import llmAgents.inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate =
          pkg:
          elem (getName pkg) [
            "torch"
            "triton"
          ]
          || (
            let
              licenses = toList (pkg.meta.license or [ ]);
            in
            # `all` holds for an empty list, so require license metadata.
            licenses != [ ]
            && all (
              license:
              license.free or false
              || elem (license.shortName or "") [
                "CUDA EULA"
                "cuDNN EULA"
                "cuSPARSELt EULA"
                "cuTENSOR EULA"
                "NCCL EULA"
              ]
            ) licenses
          );
      };

      # The package leaves out the local models to keep torch out of its closure.
      # Add them back, with PyTorch's prebuilt CUDA wheels in place of the CPU
      # build, so nothing compiles CUDA. triton is swapped too: openai-whisper
      # (via markitdown) depends on it directly, and two tritons would clash.
      package =
        (cudaPkgs.callPackage "${llmAgents}/packages/hindsight/package.nix" {
          flake = llmAgents;
          python3 = cudaPkgs.python3.override {
            # Swapping torch rebuilds everything above it locally. These three
            # pull whisper, torchaudio and PyTables builds in only for their
            # tests, which numtide already ran against the CPU torch.
            packageOverrides =
              _: prev:
              {
                torch = prev.torch-bin;
                triton = prev.triton-bin;
              }
              // genAttrs [
                "markitdown"
                "pdfplumber"
                "sentence-transformers"
              ] (name: prev.${name}.overridePythonAttrs { doCheck = false; });
          };
        }).overridePythonAttrs
          (old: {
            dependencies = old.dependencies ++ old.optional-dependencies.local-ml;
          });

      db = hindsight.database;
      databaseAddress = hosts.${hindsight.databaseHost}.tailscale.ipv4;
      address = hosts.${hindsight.host}.tailscale.ipv4;

      # Shared by the API and the web UI, which both bind the tailnet address.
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
        # The tailnet address may appear only after tailscaled settles.
        Restart = "on-failure";
        RestartSec = 10;

        # HARDENING
        # No PrivateDevices or DeviceAllow, so the API keeps /dev/nvidia*.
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

      # The API and the worker both embed and rerank on the GPU and call the LLM.
      engineUnit = unitBase // {
        # The claude-code provider drives the `claude` CLI through the Agent SDK.
        path = singleton llmAgents.packages.${system}.claude-code;
      };

      engineEnvironment = {
        HINDSIGHT_API_LLM_PROVIDER = "claude-code";
        HINDSIGHT_API_EMBEDDINGS_PROVIDER = "local";
        HINDSIGHT_API_RERANKER_PROVIDER = "local";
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
      };

      # Normal polls are 0.5 s apart, so ten minutes without one is a hang.
      workerStallSeconds = 600;
    in
    {
      # Clients and Traefik find the API through hindsight.host, so it must
      # name the host that imports this module.
      assertions = singleton {
        assertion = hindsight.host == config.networking.hostName;
        message = "hindsight.host must be ${config.networking.hostName}, which runs the Hindsight API.";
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
              HINDSIGHT_API_DATABASE_URL=postgresql://${db}:${config.sops.placeholder.hindsight_db_password}@${databaseAddress}:5432/${db}
              HINDSIGHT_API_TENANT_API_KEY=${config.sops.placeholder.hindsight_api_key}
              HINDSIGHT_API_LLM_API_KEY=${config.sops.placeholder.hindsight_claude_token}
            '';
            restartUnits = [
              "hindsight.service"
              "hindsight-worker.service"
            ];
          };

          # The UI calls the API server-side, so the key never reaches the browser.
          "hindsight-control-plane.env" = {
            content = /* bash */ ''
              HINDSIGHT_CP_DATAPLANE_API_KEY=${config.sops.placeholder.hindsight_api_key}
            '';
            restartUnits = singleton "hindsight-control-plane.service";
          };
        };
      };

      systemd = {
        services = {
          hindsight = engineUnit // {
            description = "Hindsight agent memory API";

            environment = engineEnvironment // {
              HINDSIGHT_API_HOST = address;
              HINDSIGHT_API_PORT = toString hindsight.port;
              # The worker runs as hindsight-worker.service, where its stalls are
              # visible and restartable.
              HINDSIGHT_API_WORKER_ENABLED = "false";
            };

            serviceConfig = engineService // {
              ExecStart = getExe package;
            };
          };

          # Extraction, consolidation and page refreshes. Upstream runs this inside
          # the API by default, where a hung poll loop is invisible: after the
          # database host restarted PostgreSQL, it stalled for a day while the API
          # kept accepting retains and reporting healthy.
          hindsight-worker = engineUnit // {
            description = "Hindsight agent memory worker";
            # Let the API run the schema migrations before the worker polls.
            after = engineUnit.after ++ singleton "hindsight.service";

            environment = engineEnvironment // {
              HINDSIGHT_API_WORKER_HTTP_PORT = "8889";
            };

            serviceConfig = engineService // {
              # Its health endpoint is only for the watchdog below.
              ExecStart = "${getExe' package "hindsight-worker"} --http-host 127.0.0.1";
            };
          };

          # Upstream reports poll progress but never restarts on it, because a
          # stall under database load clears by itself. Here a stall this long has
          # only been the post-restart hang, so restart the worker (not the API).
          hindsight-worker-watchdog = {
            description = "Restart a stalled Hindsight worker";
            serviceConfig = {
              Type = "oneshot";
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
              age=$(${getExe pkgs.curl} --silent --max-time 5 \
                http://127.0.0.1:${config.systemd.services.hindsight-worker.environment.HINDSIGHT_API_WORKER_HTTP_PORT}/health/live \
                | ${getExe pkgs.jq} --raw-output '.seconds_since_last_poll // empty')
              # Empty while the worker is down or has not polled yet; systemd's
              # Restart= covers a worker that exits.
              if [ -n "$age" ] && [ "''${age%.*}" -gt ${toString workerStallSeconds} ]; then
                echo "worker poll loop stalled for ''${age}s, restarting it"
                ${getExe' config.systemd.package "systemctl"} restart hindsight-worker.service
              fi
            '';
          };

          # Web UI, reached through Traefik and authentik on the database host.
          # No HINDSIGHT_CP_ACCESS_KEY: authentik is the login.
          hindsight-control-plane = unitBase // {
            description = "Hindsight web UI";
            after = unitBase.after ++ singleton "hindsight.service";

            environment = {
              HOSTNAME = address;
              PORT = toString hindsight.controlPlanePort;
              # Straight to the API on this host, not round the tailnet via Traefik.
              HINDSIGHT_CP_DATAPLANE_API_URL = "http://${address}:${toString hindsight.port}";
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
