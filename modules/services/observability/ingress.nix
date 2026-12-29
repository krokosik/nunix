{ inputs, ... }:
{
  flake.modules.nixos.observability-ingress =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      names = [
        "metrics"
        "logs"
      ];
      paths = {
        metrics = "/api/v1/write";
        logs = "/insert/native";
      };
      ports = {
        metrics = 8428;
        logs = 9428;
      };
    in
    {
      sops.secrets = {
        observability_metrics_ingest_password = {
          key = "observability/metrics_ingest_password";
          restartUnits = [
            "observability-ingest-auth.service"
            "traefik.service"
          ];
          sopsFile = "${inputs.my-secrets}/common/secrets.yaml";
        };
        observability_logs_ingest_password = {
          key = "observability/logs_ingest_password";
          restartUnits = [
            "observability-ingest-auth.service"
            "traefik.service"
          ];
          sopsFile = "${inputs.my-secrets}/common/secrets.yaml";
        };
      };

      # The rendered htpasswd file must stay out of the Nix store. sops-nix installs
      # secrets during system activation (useSystemdActivation = false), so there
      # is no sops-install-secrets.service to order this unit after.
      systemd.services = {
        observability-ingest-auth = {
          description = "Render observability ingestion Basic Auth users";
          before = singleton "traefik.service";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            User = "root";
            Group = "observability-ingest-auth";
            RuntimeDirectory = "observability-ingest-auth";
            RuntimeDirectoryMode = "0750";
            UMask = "0027";
            LoadCredential = [
              "metrics:${config.sops.secrets.observability_metrics_ingest_password.path}"
              "logs:${config.sops.secrets.observability_logs_ingest_password.path}"
            ];
          };
          script = /* bash */ ''
            set -euo pipefail
            for name in metrics logs; do
              secret="$CREDENTIALS_DIRECTORY/$name"
              test -s "$secret"
              ${getExe' pkgs.apacheHttpd "htpasswd"} -niB "anubis-$name" < "$secret" > "/run/observability-ingest-auth/$name"
              ${getExe' pkgs.coreutils "chmod"} 0640 "/run/observability-ingest-auth/$name"
            done
          '';
        };

        traefik = {
          # An ingest-auth failure must not bring down the reverse proxy for every
          # other service. The ingestion routes fail closed until usersFile exists.
          wants = singleton "observability-ingest-auth.service";
          after = singleton "observability-ingest-auth.service";
        };
      };

      users = {
        groups.observability-ingest-auth = { };

        users.traefik.extraGroups = singleton "observability-ingest-auth";
      };

      services.traefik.dynamicConfigOptions.http = {
        services = genAttrs names (name: {
          loadBalancer.servers = singleton { url = "http://127.0.0.1:${toString ports.${name}}"; };
        });
        routers = genAttrs names (name: {
          rule = "Host(`${name}-ingest.${config.constants.privateDomain}`) && Path(`${paths.${name}}`) && Method(`POST`)";
          entryPoints = [
            "tailnet"
            "tailnet6"
            "local"
            "local6"
          ];
          service = name;
          middlewares = [
            "observability-ingest-source"
            name
          ];
        });
        middlewares = {
          observability-ingest-source.ipAllowList.sourceRange = singleton "${config.nunix.hosts.anubis.tailscale.ipv4}/32";
        }
        // genAttrs names (name: {
          basicAuth.usersFile = "/run/observability-ingest-auth/${name}";
        });
      };
    };
}
