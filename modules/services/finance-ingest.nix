{ inputs, ... }:
{
  flake.modules.nixos.finance-ingest =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.fileset) toSource unions;
      inherit (lib.filesystem) pathIsRegularFile;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.options) mkOption;
      inherit (lib.types)
        listOf
        nonEmptyStr
        path
        port
        str
        ;
      cfg = config.services.finance-ingest;
      route = config.mkTraefikServices.finance-ingest;
      unit = "finance-ingest.service";
      socket = "/run/finance-ingest-parse.sock";
      secret = name: config.sops.secrets.${name}.path;

      package = pkgs.callPackage (
        { python3Packages }:
        python3Packages.buildPythonApplication {
          pname = "finance-ingest";
          version = "0.1.0";
          pyproject = true;
          # Only the Python sources: the Worker in the same directory is deployed separately.
          src = toSource {
            root = ../../finance-ingest;
            fileset = unions [
              ../../finance-ingest/pyproject.toml
              ../../finance-ingest/finance_ingest
              ../../finance-ingest/tests
            ];
          };
          build-system = singleton python3Packages.setuptools;
          dependencies = with python3Packages; [
            dkimpy
            dnspython
            pypdf
          ];
          nativeCheckInputs = singleton python3Packages.pytestCheckHook;
          meta.mainProgram = "finance-ingest-server";
        }
      ) { };

      # Both processes handle bank documents: no disk, swap or core dumps, and no privileges.
      hardening = {
        UMask = "0077";
        CapabilityBoundingSet = "";
        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ProtectProc = "invisible";
        ProcSubset = "pid";
        ProtectClock = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged @resources"
        ];
        MemorySwapMax = 0;
        LimitCORE = 0;
      };
    in
    {
      options.services.finance-ingest = {
        port = mkOption {
          type = port;
          default = 3041;
          description = "Loopback port of the receiver behind Traefik.";
        };

        sureUrl = mkOption {
          type = str;
          default = "http://127.0.0.1:${toString config.mkTraefikServices.sure.port}";
          defaultText = "the local Sure route's port";
          description = "Base URL of the Sure instance that receives the trades.";
        };

        sureAccount = mkOption {
          type = nonEmptyStr;
          default = "mTFI";
          description = "Name of the Sure investment account that holds the mTFI registers.";
        };

        trustedDkimDomains = mkOption {
          type = listOf nonEmptyStr;
          default = singleton "mbank.pl";
          description = ''
            A message is processed only with a valid DKIM signature from one of these
            domains or their subdomains. The receiver logs the verified domains of every
            message, so check them after the first forward.
          '';
        };

        clientCaFile = mkOption {
          type = path;
          default = "${inputs.my-secrets}/finance-ingest/ca.crt";
          description = "CA of the client certificate the Cloudflare Email Worker presents.";
        };
      };

      config = {
        assertions = singleton {
          assertion = pathIsRegularFile cfg.clientCaFile;
          message = "finance-ingest: missing ${cfg.clientCaFile}; run `just finance-ingest-secrets` first.";
        };

        users = {
          users.finance-ingest = {
            isSystemUser = true;
            group = "finance-ingest";
          };
          groups.finance-ingest = { };
        };

        # One parser instance per document, without network access. It alone holds the PESEL.
        systemd.sockets.finance-ingest-parse = {
          wantedBy = singleton "sockets.target";
          listenStreams = singleton socket;
          socketConfig = {
            Accept = true;
            SocketUser = "finance-ingest";
            SocketGroup = "finance-ingest";
            SocketMode = "0600";
            MaxConnections = 4;
          };
        };

        systemd.services = {
          "finance-ingest-parse@" = {
            description = "Parse one mTFI confirmation";
            serviceConfig = hardening // {
              ExecStart = getExe' package "finance-ingest-parse";
              StandardInput = "socket";
              StandardOutput = "socket";
              StandardError = "journal";
              DynamicUser = true;
              LoadCredential = "pesel:${secret "finance_ingest_pesel"}";
              PrivateNetwork = true;
              RestrictAddressFamilies = "none";
              IPAddressDeny = "any";
              MemoryMax = "512M";
              RuntimeMaxSec = 60;
            };
          };

          finance-ingest = {
            description = "Receive forwarded mTFI confirmations and book them in Sure";
            wantedBy = singleton "multi-user.target";
            wants = singleton "network-online.target";
            after = singleton "network-online.target";
            environment.FINANCE_INGEST_CONFIG = (pkgs.formats.json { }).generate "finance-ingest.json" {
              listenAddress = "127.0.0.1";
              inherit (cfg)
                port
                sureUrl
                sureAccount
                trustedDkimDomains
                ;
              parserSocket = socket;
            };
            serviceConfig = hardening // {
              ExecStart = getExe' package "finance-ingest-server";
              User = "finance-ingest";
              Group = "finance-ingest";
              LoadCredential = "sure-api-key:${secret "finance_ingest_sure_api_key"}";
              # Sure, the parser socket and the local resolver for DKIM keys.
              IPAddressAllow = "localhost";
              IPAddressDeny = "any";
              RestrictAddressFamilies = [
                "AF_UNIX"
                "AF_INET"
                "AF_INET6"
              ];
              MemoryMax = "256M";
              Restart = "on-failure";
            };
          };
        };

        sops.secrets = {
          finance_ingest_pesel.key = "finance_ingest/pesel";
          finance_ingest_sure_api_key = {
            key = "finance_ingest/sure_api_key";
            restartUnits = singleton unit;
          };
        };

        # Only the Worker's client certificate gets through. No CrowdSec AppSec: it would
        # inspect base64 PDFs, and scanners never complete the handshake anyway.
        # Named options do not inherit `default`: copy it and add the client certificate.
        services.traefik.dynamicConfigOptions.tls.options.finance-ingest-mtls = {
          inherit (config.services.traefik.dynamicConfigOptions.tls.options.default)
            minVersion
            sniStrict
            curvePreferences
            ;
          clientAuth = {
            caFiles = singleton cfg.clientCaFile;
            clientAuthType = "RequireAndVerifyClientCert";
          };
        };

        mkTraefikServices.finance-ingest = {
          inherit (cfg) port;
          public = true;
          chain = singleton "middlewares-rate-limit";
          tlsOptions = "finance-ingest-mtls";
        };

        mkObservabilityServices.finance-ingest = {
          units = singleton unit;
          logAlerts =
            let
              alert = name: phrase: summary: {
                alert = "FinanceIngest${name}";
                interval = "5m";
                expr = /* logsql */ ''
                  _time:10m _SYSTEMD_UNIT:="${unit}" "${phrase}"
                  | stats by (_HOSTNAME) count() as events
                  | filter events:>0
                '';
                labels = {
                  severity = "warning";
                  service = "finance-ingest";
                };
                annotations.summary = summary;
              };
            in
            [
              (alert "Rejected" "rejected:"
                "A forwarded confirmation was rejected; the bounce is in the Proton inbox"
              )
              (alert "ChainGap" "missing from the chain"
                "An mTFI register misses a confirmation; forward the missing e-mail again"
              )
              (alert "Deferred" "deferred:" "Booking a confirmation failed; Proton retries it")
            ];
        };

        mkObservability = {
          inactiveAlertUnits = singleton unit;
          repeatedErrorUnits = singleton unit;
        };
      };
    };
}
