{

  flake.modules.nixos.finance-ingest =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.strings) concatStringsSep;
      inherit (lib.meta) getExe';
      inherit (lib.options) mkOption;
      inherit (lib.types)
        listOf
        nonEmptyStr
        port
        str
        ;
      cfg = config.services.finance-ingest;
      unit = "finance-ingest.service";
      certificate = config.security.acme.certs.${cfg.hostname}.directory;
      socket = "/run/finance-ingest-parse.sock";
      secret = name: config.sops.secrets.${name}.path;

      package = pkgs.callPackage ../../finance-ingest/package.nix { };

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
          default = 2525;
          description = ''
            SMTP port of the receiver. The edge forwards public port 25 here with a PROXY
            protocol header; keep it equal to the ingress origin's forwarded port.
          '';
        };

        domain = mkOption {
          type = nonEmptyStr;
          default = "ingest.${config.constants.publicDomain}";
          defaultText = "ingest.<publicDomain>";
          description = "Domain of the recipient address. Its MX record names `hostname`.";
        };

        hostname = mkOption {
          type = nonEmptyStr;
          default = config.constants.publicDomain;
          defaultText = "<publicDomain>";
          description = ''
            Mail host name: the MX target, the SMTP greeting and the STARTTLS certificate.
            It needs A and AAAA records for the ingress edge, not a CNAME.
          '';
        };

        setupDkimDomains = mkOption {
          type = listOf nonEmptyStr;
          default = [ ];
          example = [ "proton.me" ];
          description = ''
            Setup only, keep empty otherwise. Messages signed by these domains are not booked:
            their https links to the same domains go to the journal (`setup:` lines) and the
            message is accepted. Set it to read the forwarding provider's confirmation link.
          '';
        };

        allowedSources = mkOption {
          type = listOf str;
          default = [ ];
          example = [ "10.253.43.1" ];
          description = "Addresses allowed to connect besides localhost: the edge proxy.";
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
      };

      config = {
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
            wants = [
              "network-online.target"
              "acme-${cfg.hostname}.service"
            ];
            after = [
              "network-online.target"
              "acme-${cfg.hostname}.service"
            ];
            environment.FINANCE_INGEST_CONFIG = (pkgs.formats.json { }).generate "finance-ingest.json" {
              listenAddress = "0.0.0.0";
              proxyProtocolTimeout = 10;
              inherit (cfg)
                hostname
                port
                sureUrl
                sureAccount
                setupDkimDomains
                trustedDkimDomains
                ;
              parserSocket = socket;
            };
            serviceConfig = hardening // {
              ExecStart = getExe' package "finance-ingest-server";
              User = "finance-ingest";
              Group = "finance-ingest";
              LoadCredential = [
                "sure-api-key:${secret "finance_ingest_sure_api_key"}"
                "recipient:${secret "finance_ingest_recipient"}"
                "certificate:${certificate}/fullchain.pem"
                "key:${certificate}/key.pem"
              ];
              # The edge proxy, Sure, the parser socket and the local resolver for DKIM keys.
              IPAddressAllow = concatStringsSep " " ([ "localhost" ] ++ cfg.allowedSources);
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
          finance_ingest_recipient = {
            key = "finance_ingest/recipient";
            restartUnits = singleton unit;
          };
          finance_ingest_cf_dns_api_token.key = "cf/dns_api_token";
        };

        # A public certificate for STARTTLS. Senders rarely verify it, but it costs nothing.
        security.acme = {
          acceptTerms = true;
          certs.${cfg.hostname} = {
            email = config.constants.systemEmail;
            dnsProvider = "cloudflare";
            dnsResolver = "1.1.1.1:53";
            credentialFiles.CF_DNS_API_TOKEN_FILE = secret "finance_ingest_cf_dns_api_token";
            reloadServices = singleton unit;
          };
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
