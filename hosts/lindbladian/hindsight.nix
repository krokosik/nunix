# Hindsight agent memory API. It runs here for the GPU (local embeddings and
# reranking); the banks live in PostgreSQL on nunix.hindsight.databaseHost,
# which also routes the tailnet URL to this host.
{
  config,
  inputs,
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
  inherit (lib.meta) getExe;
  inherit (lib.strings) getName;
  inherit (config.nunix) hindsight hosts;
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
in
{
  # Clients and Traefik find the API through nunix.hindsight.host, so it must
  # name the host that imports this module.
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
          HINDSIGHT_API_DATABASE_URL=postgresql://${db}:${config.sops.placeholder.hindsight_db_password}@${databaseAddress}:5432/${db}
          HINDSIGHT_API_TENANT_API_KEY=${config.sops.placeholder.hindsight_api_key}
          HINDSIGHT_API_LLM_API_KEY=${config.sops.placeholder.hindsight_claude_token}
        '';
        restartUnits = singleton "hindsight.service";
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

  systemd.services = {
    hindsight = unitBase // {
      description = "Hindsight agent memory API";

      # The claude-code provider drives the `claude` CLI through the Agent SDK.
      path = singleton llmAgents.packages.${system}.claude-code;

      environment = {
        HINDSIGHT_API_HOST = address;
        HINDSIGHT_API_PORT = toString hindsight.port;
        HINDSIGHT_API_LLM_PROVIDER = "claude-code";
        HINDSIGHT_API_EMBEDDINGS_PROVIDER = "local";
        HINDSIGHT_API_RERANKER_PROVIDER = "local";
        HINDSIGHT_API_TENANT_EXTENSION = "hindsight_api.extensions.builtin.tenant:ApiKeyTenantExtension";
        # Models download here on first start.
        HF_HOME = "/var/lib/hindsight/huggingface";
        HOME = "/var/lib/hindsight";
      };

      serviceConfig = serviceBase // {
        ExecStart = getExe package;
        EnvironmentFile = config.sops.templates."hindsight.env".path;
        StateDirectory = "hindsight";
      };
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
}
