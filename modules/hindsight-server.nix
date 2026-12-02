# Hindsight agent memory: the API, its background worker, the decision model
# and the web UI. The banks live in PostgreSQL on nunix.hindsight.databaseHost,
# which also routes the tailnet URLs to this host.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib.lists) singleton;
  inherit (lib.meta) getExe getExe';
  inherit (lib.modules) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types)
    attrsOf
    ints
    package
    port
    str
    ;
  inherit (config.nunix) hindsight hosts;
  cfg = hindsight.server;
  llmAgents = inputs.llm-agents;
  system = pkgs.stdenv.hostPlatform.system;
  packages = pkgs.callPackage ../pkgs/hindsight/server.nix { inherit llmAgents; };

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
    HINDSIGHT_API_LLM_MODEL = cfg.llmModel;
    HINDSIGHT_API_EMBEDDINGS_PROVIDER = "local";
    HINDSIGHT_API_EMBEDDINGS_LOCAL_MODEL = cfg.embeddingsModel;
    HINDSIGHT_API_RERANKER_PROVIDER = "local";
    HINDSIGHT_API_RERANKER_LOCAL_MODEL = cfg.rerankerModel;
    # Both run a 13-15M-parameter transformer, cheap on the CPU. On the GPU
    # each process held about 1 GB (CUDA context and cached allocations),
    # which left whisper-server too little to start. The GPU stays for the
    # decision model.
    HINDSIGHT_API_EMBEDDINGS_LOCAL_FORCE_CPU = "true";
    HINDSIGHT_API_RERANKER_LOCAL_FORCE_CPU = "true";
    # Upstream sizes every native pool to all cores and runs several calls at
    # once; on a desktop that competes with interactive work.
    OMP_NUM_THREADS = toString cfg.threads;
    HINDSIGHT_API_EMBEDDINGS_LOCAL_MAX_CONCURRENT = toString cfg.concurrency.embeddings;
    HINDSIGHT_API_RERANKER_LOCAL_MAX_CONCURRENT = toString cfg.concurrency.reranker;
    # The local decision server speaks the same System One API as Hindsight
    # Inference. It listens on loopback without a key, because its CLI takes
    # the key only as an argument, which every local user could read; the
    # client refuses an empty key, hence the placeholder.
    HINDSIGHT_API_DECISION_MODEL_PROVIDER = "hindsight";
    HINDSIGHT_API_DECISION_MODEL_BASE_URL = "http://127.0.0.1:${toString cfg.decision.port}";
    HINDSIGHT_API_DECISION_MODEL_API_KEY = "local";
    HINDSIGHT_API_DECISION_MODEL_MAX_CONCURRENT = toString cfg.concurrency.decision;
    HINDSIGHT_API_TENANT_EXTENSION = "hindsight_api.extensions.builtin.tenant:ApiKeyTenantExtension";
    # Models download here on first start.
    HF_HOME = "/var/lib/hindsight/huggingface";
    HOME = "/var/lib/hindsight";
  }
  // cfg.environment;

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

  watchdog = cfg.worker.watchdog;
in
{
  options.nunix.hindsight.server = {
    enable = mkEnableOption "the Hindsight API, worker, decision model and web UI on this host";

    package = mkOption {
      type = package;
      default = packages.hindsight;
      defaultText = "llm-agents' hindsight with PyTorch's CUDA wheels";
      description = "Hindsight server package.";
    };

    llmModel = mkOption {
      type = str;
      # Upstream defaults to Sonnet. Haiku ranks near the top of Hindsight's
      # own all-operations benchmark (Sonnet isn't benchmarked) at far less
      # subscription quota.
      default = "claude-haiku-5-5";
      description = "Claude model the claude-code provider uses for every LLM stage.";
    };

    embeddingsModel = mkOption {
      type = str;
      default = "hindsight-ai/hs-embed-1";
      description = ''
        Local embedding model (Hugging Face id). Multilingual with an 8k
        context, unlike the English-only bge-small default. Changing it means
        running `hindsight-admin reembed --all-schemas`, then
        `reembed --finish --all-schemas`, with the API's environment file.
      '';
    };

    rerankerModel = mkOption {
      type = str;
      default = "hindsight-ai/hs-rerank-1";
      description = "Local cross-encoder reranker (Hugging Face id).";
    };

    decision = {
      package = mkOption {
        type = package;
        default = packages.decision;
        defaultText = "the serving package from the hs-decide-1-flash repository";
        description = "Serving package for the decision model.";
      };

      revision = mkOption {
        type = str;
        default = cfg.decision.package.modelRevision;
        defaultText = "the revision the serving package was taken from";
        description = "hs-decide-1-flash revision to download and serve.";
      };

      port = mkOption {
        type = port;
        default = 8890;
        description = "Loopback port of the decision server.";
      };

      maxRequestTokens = mkOption {
        type = ints.positive;
        # Hindsight sends pools of up to 54k tokens to a custom URL; PyTorch
        # keeps the peak allocation cached, which grew the server past 6 GB of
        # VRAM. Longer requests are refused and Hindsight splits them.
        default = 16384;
        description = "Longest request the decision server accepts.";
      };
    };

    worker = {
      slots = mkOption {
        type = ints.positive;
        default = 2;
        description = "Background tasks the worker runs at once (upstream: 10).";
      };

      httpPort = mkOption {
        type = port;
        default = 8889;
        description = "Loopback port of the worker's health endpoint.";
      };

      watchdog = {
        stallSeconds = mkOption {
          type = ints.positive;
          # Normal polls are 0.5 s apart.
          default = 600;
          description = "Seconds without a poll after which a probe counts as failed.";
        };

        failures = mkOption {
          type = ints.positive;
          default = 3;
          description = "Consecutive failed probes, 2 minutes apart, before a restart.";
        };

        graceSeconds = mkOption {
          type = ints.positive;
          default = 300;
          description = "Seconds after the worker starts during which probes are skipped.";
        };
      };
    };

    threads = mkOption {
      type = ints.positive;
      default = 4;
      description = "Native CPU threads (OMP_NUM_THREADS) per Hindsight process.";
    };

    concurrency = {
      embeddings = mkOption {
        type = ints.positive;
        default = 1;
        description = "Embedding calls run at once per process (upstream: 4).";
      };

      reranker = mkOption {
        type = ints.positive;
        default = 1;
        description = "Rerank calls run at once per process (upstream: 4).";
      };

      decision = mkOption {
        type = ints.positive;
        # The server answers one request at a time anyway.
        default = 1;
        description = "Decision requests in flight per process (upstream: 24).";
      };
    };

    cpuQuota = mkOption {
      type = str;
      default = "400%";
      description = "CPU quota of hindsight.slice, shared by every Hindsight service.";
    };

    environment = mkOption {
      type = attrsOf str;
      default = { };
      description = "Extra settings for the API and the worker, applied over the defaults.";
    };
  };

  config = mkIf cfg.enable {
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
          CPUQuota = cfg.cpuQuota;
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
            ExecStart = getExe cfg.package;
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
            HINDSIGHT_API_WORKER_HTTP_PORT = toString cfg.worker.httpPort;
            HINDSIGHT_API_WORKER_MAX_SLOTS = toString cfg.worker.slots;
          };

          serviceConfig = engineService // {
            # The worker skips migrations and the API runs them before it
            # serves, so a healthy API means a current schema. `after` alone
            # only orders the starts.
            ExecStartPre = "${curl} --fail --silent --output /dev/null --max-time 5 --retry 60 --retry-delay 2 --retry-connrefused --retry-all-errors ${apiUrl}/health";
            TimeoutStartSec = "5min";
            # Its health endpoint is only for the watchdog below.
            ExecStart = "${getExe' cfg.package "hindsight-worker"} --http-host 127.0.0.1";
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
            if [ $(( $(date +%s) - $(date --date "$since" +%s) )) -lt ${toString watchdog.graceSeconds} ]; then
              exit 0
            fi

            age=$(${curl} --fail --silent --max-time 5 http://127.0.0.1:${toString cfg.worker.httpPort}/health/live \
              | ${getExe pkgs.jq} --raw-output '.seconds_since_last_poll // "none"') || age=""
            case "$age" in
              "" | none | *[!0-9.]*) ;;
              *)
                if [ "''${age%.*}" -le ${toString watchdog.stallSeconds} ]; then
                  echo 0 > "$state"
                  exit 0
                fi
                ;;
            esac

            failures=$(( $(cat "$state" 2>/dev/null || echo 0) + 1 ))
            echo "$failures" > "$state"
            echo "worker probe failed ($failures/${toString watchdog.failures}): ''${age:-no valid answer}"
            if [ "$failures" -ge ${toString watchdog.failures} ]; then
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
            OMP_NUM_THREADS = toString cfg.threads;
            # Grow and return GPU memory in segments rather than keeping every
            # peak-sized block cached.
            PYTORCH_CUDA_ALLOC_CONF = "expandable_segments:True";
          };

          serviceConfig = serviceBase // {
            ExecStart = "${getExe cfg.decision.package} serve hindsight-ai/hs-decide-1-flash --engine transformers --revision ${cfg.decision.revision} --host 127.0.0.1 --port ${toString cfg.decision.port} --max-request-tokens ${toString cfg.decision.maxRequestTokens}";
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
}
