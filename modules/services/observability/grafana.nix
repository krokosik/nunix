{ ... }:
{
  flake.modules.nixos.observability-grafana =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) mapAttrs;
      inherit (lib.generators) toJSON;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.strings) removePrefix;
      tailscaleAddresses = pkgs.writeText "tailscale-addresses.json" (
        toJSON { } (mapAttrs (_: { tailscale, ... }: tailscale) config.nunix.hosts)
      );
      # Split-out core plugins that nixpkgs does not package yet.
      grafanaPlugins = pkgs.grafanaPlugins // {
        # CrowdSec DB datasource.
        grafana-postgresql-datasource = pkgs.grafanaPlugins.grafanaPlugin {
          pname = "grafana-postgresql-datasource";
          version = "14.1.0";
          packages.linux-amd64 = {
            url = "https://grafana.com/api/plugins/grafana-postgresql-datasource/versions/14.1.0/download?os=linux&arch=amd64";
            hash = "sha256-fBr81VC6GIe9XebTBnTjznzNRSw5Y54kiNuaU7NNnSc=";
          };
        };
        # Flow panel of the CrowdSec attacks dashboard.
        canvas = pkgs.grafanaPlugins.grafanaPlugin {
          pname = "canvas";
          version = "13.4.1";
          packages.any = {
            url = "https://grafana.com/api/plugins/canvas/versions/13.4.1/download";
            hash = "sha256-PKWuJ4VZUAjOOB+Z+o4V+J437uzcK6pjpHj7OK7/jfc=";
          };
        };
      };
      dashboards = pkgs.callPackage (
        { runCommand }:
        runCommand "observability-dashboards" { } /* bash */ ''
          ${getExe' pkgs.coreutils "mkdir"} "$out"
          for source in ${./_dashboards}/*.json; do
            name="$(${getExe' pkgs.coreutils "basename"} "$source")"
            ${getExe pkgs.jq} --arg name "$name" --slurpfile tailscaleAddresses ${tailscaleAddresses} --from-file ${./_assets/prepare-dashboards.jq} "$source" > "$out/$name"
          done
          ${getExe pkgs.jq} --exit-status --slurp '
            (map(.uid) | length == (unique | length)) and
            all(.[]; (.title | type == "string") and (.uid | type == "string"))
          ' "$out"/*.json > /dev/null
        ''
      ) { };
    in
    {
      mkAuthentik.oidcApps.grafana = {
        # The Authentik application host and callback must use the same
        # hostname as Grafana's Traefik route and root_url.
        host = removePrefix "https://" config.mkTraefikServices.grafana.fullHostname;
        displayName = "Grafana";
        displayGroup = "Infrastructure";
        accessGroup = "admins";
        launchUrl = config.mkTraefikServices.grafana.fullHostname;
        redirectUris = singleton "${config.mkTraefikServices.grafana.fullHostname}/login/generic_oauth";
      };

      mkTraefikServices.grafana = {
        port = config.services.grafana.settings.server.http_port;
        public = true;
        # Authentik OIDC gates login; the chain adds CrowdSec, geoblock and rate limits.
        chain = singleton "chain-no-auth";
      };

      sops = {
        secrets = {
          grafana_secret_key = {
            key = "grafana/secret_key";
            owner = "grafana";
            restartUnits = singleton "grafana.service";
          };

          grafana_admin_password = {
            key = "grafana/admin_password";
            owner = "grafana";
            restartUnits = singleton "grafana.service";
          };
        };

        templates."grafana-oauth.env" = {
          content = /* bash */ ''
            GF_AUTH_GENERIC_OAUTH_CLIENT_ID=${
              config.sops.placeholder.${config.mkAuthentik.oidcApps.grafana.credentials.clientId.secretName}
            }
            GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET=${
              config.sops.placeholder.${config.mkAuthentik.oidcApps.grafana.credentials.clientSecret.secretName}
            }
          '';
          owner = "grafana";
          restartUnits = singleton "grafana.service";
        };
      };

      systemd.services.grafana.serviceConfig.EnvironmentFile =
        singleton
          config.sops.templates."grafana-oauth.env".path;

      services.grafana = {
        enable = true;
        # Declarative plugins replace Grafana's own plugin directory, so core
        # plugins that Grafana 13 ships separately must be listed here too
        # (NixOS 26.11 release notes).
        declarativePlugins = with grafanaPlugins; [
          prometheus
          victoriametrics-logs-datasource
          grafana-postgresql-datasource
          canvas
        ];
        settings = {
          server = {
            http_addr = "127.0.0.1";
            http_port = 3001;
            root_url = config.mkTraefikServices.grafana.fullHostname;
          };
          security = {
            secret_key = "$__file{${config.sops.secrets.grafana_secret_key.path}}";
            admin_password = "$__file{${config.sops.secrets.grafana_admin_password.path}}";
            cookie_secure = true;
          };
          # Internet-facing: only offer Authentik login. The admin password stays
          # usable for the HTTP API.
          auth.disable_login_form = true;
          "auth.anonymous".enabled = false;
          analytics.reporting_enabled = false;
          users.auto_assign_org_role = "Viewer";
          "auth.generic_oauth" = {
            enabled = true;
            name = "Authentik";
            allow_sign_up = true;
            scopes = "openid email profile";
            auth_url = "${config.mkTraefikServices.authentik.fullHostname}/application/o/authorize/";
            token_url = "${config.mkTraefikServices.authentik.fullHostname}/application/o/token/";
            api_url = "${config.mkTraefikServices.authentik.fullHostname}/application/o/userinfo/";
            role_attribute_path = "contains(groups[*], 'admins') && 'Admin' || 'Viewer'";
          };
        };
        provision = {
          enable = true;
          dashboards.settings.providers = singleton {
            name = "observability";
            folder = "Observability";
            disableDeletion = false;
            allowUiUpdates = false;
            options.path = "${dashboards}";
          };

          datasources.settings = {
            prune = true;
            datasources = [
              {
                name = "VictoriaMetrics";
                uid = "victoriametrics";
                type = "prometheus";
                url = "http://${config.services.victoriametrics.listenAddress}";
                isDefault = true;
                jsonData.timeInterval = "30s";
              }
              {
                name = "VictoriaLogs";
                uid = "victorialogs";
                type = "victoriametrics-logs-datasource";
                url = "http://${config.services.victorialogs.listenAddress}";
              }
              {
                name = "Alertmanager";
                uid = "alertmanager";
                type = "alertmanager";
                url = "http://127.0.0.1:${toString config.services.prometheus.alertmanager.port}";
                jsonData.implementation = "prometheus";
              }
              {
                # CrowdSec's LAPI database; peer auth as the grafana OS user, with
                # read-only grants made by crowdsec.service's postStart.
                name = "CrowdSec DB";
                uid = "crowdsecdb";
                type = "grafana-postgresql-datasource";
                url = "/run/postgresql";
                user = "grafana";
                jsonData = {
                  database = "crowdsec";
                  sslmode = "disable";
                  maxOpenConns = 5;
                  timezone = "+00:00";
                };
              }
            ];
          };
        };
      };
    };
}
