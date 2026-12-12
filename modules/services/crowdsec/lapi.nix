{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (config.flake.modules) nixos;
  inherit (lib.attrsets) attrNames mapAttrs;
  inherit (lib.lists) singleton;
  inherit (lib.modules) mkMerge;
  agents = attrNames config.nunix.crowdsec.agents;
in
{
  flake.modules.nixos = mkMerge [
    # Collector: the registered LAPI host imports the LAPI aspect.
    (mapAttrs (_: _: { imports = singleton nixos.crowdsec-lapi; }) config.nunix.crowdsec.lapi)

    # The central CrowdSec Local API: the decision database (PostgreSQL), AppSec
    # WAF and bot challenge, CAPI/console, and registration of the agents and
    # firewall bouncers registered in nunix.crowdsec.agents.
    {
      crowdsec-lapi =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          inherit (lib.attrsets) attrValues filterAttrs;
          inherit (lib.lists) map singleton;
          inherit (lib.meta) getExe getExe';
          inherit (lib.modules) mkForce mkIf;
          inherit (lib.strings) concatMapStrings removePrefix;
          secretspath = "${inputs.my-secrets}";
          cscliExe = getExe' config.services.crowdsec.package "cscli";
          jqExe = getExe pkgs.jq;
          psqlExe = getExe' config.services.postgresql.package "psql";
          run0Exe = getExe' config.systemd.package "run0";

          botScopeConfig = "local/bot-challenge-scope";
          botSecretConfig = "local/bot-challenge-secret";
          botChallengeHosts = map (svc: removePrefix "https://" svc.fullHostname) (
            attrValues (filterAttrs (_: svc: svc.botChallenge) config.mkTraefikServices)
          );
        in
        {
          imports = singleton nixos.crowdsec;

          environment = {
            # cscli must be run as crowdsec user
            shellAliases.cscli = "${run0Exe} --user crowdsec ${cscliExe}";
          };

          services = {
            crowdsec = {
              hub = {
                collections = [
                  "crowdsecurity/iptables"
                  "crowdsecurity/appsec-virtual-patching"
                  "crowdsecurity/appsec-generic-rules"
                  # Default threshold bundle only: the appsec-bot-* wildcard below
                  # loads every installed bundle and the strictest one wins.
                  "crowdsecurity/appsec-bot-challenge"
                ];

                appsec-configs = singleton "crowdsecurity/appsec-default";
              };

              settings.acquisitions = singleton {
                source = "appsec";
                listen_addr = "127.0.0.1:7422";
                appsec_configs = [
                  "crowdsecurity/appsec-default"
                  "crowdsecurity/appsec-bot-*"
                  botScopeConfig
                  botSecretConfig
                ];
                labels.type = "appsec";
              };

              # Serve the bot challenge only on routes that opted in with
              # mkTraefikServices.<name>.botChallenge; the WAF still covers all routes.
              settings.appsecConfigs = singleton {
                name = botScopeConfig;
                inband.pre_eval = singleton {
                  filter = "!(req.Host in ${builtins.toJSON botChallengeHosts})";
                  apply = singleton ''ExemptFromChallenge("route-not-opted-in")'';
                };
              };

              # crowdsec-setup enrolls into the console on every run; cscli
              # skips an instance that is already enrolled.
              # console.yaml keeps upstream's defaults: nothing shared beyond the
              # signals of unmodified hub scenarios (online_client.sharing).
              settings.console.enrollKeyFile = config.sops.secrets.crowdsec_console_token.path;

              settings.config.db_config = {
                type = "pgx";
                # Directory holding the .s.PGSQL.5432 socket; peer auth as the crowdsec user.
                db_path = "/run/postgresql/";
                user = "crowdsec";
                db_name = "crowdsec";
                sslmode = "disable";
              };

              settings.config.api.server = {
                enable = true;
                listen_uri = "127.0.0.1:8420";
                online_client = {
                  credentials_path = "${config.services.crowdsec.settings.config.config_paths.data_dir}/online_api_credentials.yaml";
                  sharing = true;
                  pull = {
                    community = true;
                    blocklists = true;
                  };
                };
              };
            };

            # The LAPI database. Both roles match their service users for Unix socket
            # peer authentication; grafana only gets read grants (see postStart).
            postgresql = {
              ensureDatabases = singleton "crowdsec";
              ensureUsers = [
                {
                  name = "crowdsec";
                  ensureDBOwnership = true;
                }
                { name = "grafana"; }
              ];
            };
            crowdsec-firewall-bouncer.registerBouncer.enable = true;
          };

          systemd.services = {
            crowdsec = {
              requires = singleton "postgresql.service";
              after = [
                "postgresql.service"
                "postgresql-setup.service"
              ];
              wants = singleton "postgresql-setup.service";
              # State that lives in the LAPI database and has no upstream option.
              postStart = /* bash */ ''
                CSCLI="${cscliExe}"

                # Read-only access for the Grafana dashboard. CrowdSec owns the tables it
                # migrates, so it grants; machines and bouncers are column-limited so
                # password and API-key hashes stay unreadable.
                ${psqlExe} --host=/run/postgresql --dbname=crowdsec --quiet --set=ON_ERROR_STOP=1 --command='
                  GRANT USAGE ON SCHEMA public TO grafana;
                  GRANT SELECT ON alerts, events, decisions, meta TO grafana;
                  GRANT SELECT (id, machine_id) ON machines TO grafana;
                  GRANT SELECT (name, type, version, last_pull, revoked) ON bouncers TO grafana;
                '

                # Register every remote agent and its firewall bouncer under the
                # agent's hostname, with the shared agent credentials.
                ${concatMapStrings (host: /* bash */ ''
                  if ! $CSCLI machines list --output json | ${jqExe} --exit-status '.[] | select(.machineId == "${host}")' > /dev/null; then
                    $CSCLI machines add ${host} --password "$(< ${config.sops.secrets.crowdsec_agent_machine_password.path})" -f - > /dev/null
                  fi
                  if ! $CSCLI bouncers list --output json | ${jqExe} --exit-status '.[] | select(.name == "${host}-bouncer")' > /dev/null; then
                    $CSCLI bouncers add ${host}-bouncer --key "$(< ${config.sops.secrets.crowdsec_agent_bouncer_key.path})"
                  fi
                '') agents}

                # The Traefik bouncer plugin authenticates with a pre-shared key.
                if ! $CSCLI bouncers list --output json | ${jqExe} --exit-status '.[] | select(.name == "traefik-bouncer")' > /dev/null; then
                   $CSCLI bouncers add traefik-bouncer --key "$(< ${config.sops.secrets.crowdsec_traefik_bouncer_key.path})"
                fi

                # Never act on authenticated tailnet peers, whichever source reports them:
                # local alerts, cscli, and the community and third-party blocklists.
                if ! $CSCLI allowlists inspect tailnet > /dev/null 2>&1; then
                  $CSCLI allowlists create tailnet --description "Authenticated Tailscale peers"
                fi

                $CSCLI allowlists add tailnet 100.64.0.0/10 || true
                $CSCLI allowlists add tailnet fd7a:115c:a1e0::/48 || true
              '';
            };

            # Upstream forbids every socket family here, but cscli reaches the
            # LAPI database over the PostgreSQL Unix socket.
            crowdsec-firewall-bouncer-register = {
              requires = singleton "postgresql.service";
              after = singleton "postgresql.service";
              serviceConfig.RestrictAddressFamilies = mkForce (singleton "AF_UNIX");
            };

            crowdsec-setup = {
              requires = singleton "postgresql.service";
              after = [
                "postgresql.service"
                "postgresql-setup.service"
              ];
              wants = singleton "postgresql-setup.service";
              serviceConfig = {
                # Upstream registers this engine only when its credentials file is missing.
                # Re-register when the database lacks the machine (e.g. after moving it).
                ExecStartPost = getExe (
                  pkgs.writeShellApplication {
                    name = "crowdsec-ensure-local-machine";
                    runtimeInputs = [ config.services.crowdsec.package ];
                    text = ''
                      if ! cscli machines list --output json | ${jqExe} --exit-status '.[] | select(.machineId == "${config.services.crowdsec.name}")' > /dev/null; then
                        echo "Local machine missing from the database. Re-registering..."
                        cscli machines add "${config.services.crowdsec.name}" --auto --force --file ${config.services.crowdsec.settings.config.api.client.credentials_path}
                      fi
                    '';
                  }
                );
              };
            };
          };

          mkTraefikServices.crowdsec = {
            host = "127.0.0.1";
            port = 8420;
            chain = singleton "chain-tailscale";
          };

          # The challenge master secret signs the challenge cookies; a stable one
          # keeps solved challenges valid across restarts. sops-nix links the
          # rendered config next to the Nix-generated appsec-configs.
          sops.templates."crowdsec-bot-challenge-secret.yaml" = {
            path = "${config.services.crowdsec.settings.config.config_paths.config_dir}/appsec-configs/local-bot-challenge-secret.yaml";
            owner = config.users.users.crowdsec.name;
            mode = "0400";
            restartUnits = singleton "crowdsec.service";
            content = builtins.toJSON {
              name = botSecretConfig;
              challenge.master_secret = config.sops.placeholder.crowdsec_bot_master_secret;
            };
          };

          sops.secrets = {
            crowdsec_bot_master_secret = {
              key = "crowdsec/bot_master_secret";
              restartUnits = singleton "crowdsec.service";
            };
            # Passed to crowdsec-setup with LoadCredential, so root may own it.
            crowdsec_console_token = {
              key = "crowdsec/console_token";
              mode = "0400";
              restartUnits = singleton "crowdsec-setup.service";
            };
            crowdsec_agent_machine_password = mkIf (agents != [ ]) {
              sopsFile = "${secretspath}/server/secrets.yaml";
              key = "crowdsec/vps_machine_password";
              mode = "0400";
              owner = config.users.users.crowdsec.name;
              restartUnits = singleton "crowdsec.service";
            };
            crowdsec_agent_bouncer_key = mkIf (agents != [ ]) {
              sopsFile = "${secretspath}/server/secrets.yaml";
              key = "crowdsec/vps_bouncer_key";
              mode = "0400";
              owner = config.users.users.crowdsec.name;
              restartUnits = singleton "crowdsec.service";
            };
          };
        };
    }
  ];
}
