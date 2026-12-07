{ ... }:
{
  flake.modules.nixos.observability-alertmanager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkAfter mkForce;
      # Alertmanager removes sent notifications from its state at the retention limit and
      # would notify again, so a one-off repeat_interval only holds while retention is at least as long
      notificationRetention = "8760h";
      configuration = {
        global.telegram_bot_token_file = config.sops.secrets.alertmanager_telegram_token.path;
        templates = singleton "${./_assets/telegram.tmpl}";
        route = {
          receiver = "telegram";
          group_by = [
            "alertname"
            "host"
            "service"
          ];
          group_wait = "30s";
          group_interval = "5m";
          repeat_interval = "4h";
          routes = [
            {
              receiver = "telegram-once";
              matchers = singleton ''alertname="AuthentikUserSignup"'';
              group_by = [
                "alertname"
                "_HOSTNAME"
                "username"
              ];
              group_wait = "0s";
              group_interval = "30s";
              repeat_interval = "24h";
            }
            {
              # Notify once per pending reboot: no repeats, no resolved message
              receiver = "telegram-once";
              matchers = singleton ''alertname="HostRebootRequired"'';
              group_by = [
                "alertname"
                "host"
              ];
              repeat_interval = notificationRetention;
            }
            {
              receiver = "email";
              matchers = singleton ''channel="email"'';
            }
          ];
        };
        receivers = [
          {
            name = "telegram-once";
            telegram_configs = singleton {
              chat_id = 1;
              send_resolved = false;
              parse_mode = "HTML";
              message = ''{{ template "nunix.telegram" . }}'';
            };
          }
          {
            name = "telegram";
            telegram_configs = singleton {
              chat_id = 1;
              send_resolved = true;
              parse_mode = "HTML";
              message = ''{{ template "nunix.telegram" . }}'';
            };
          }
          {
            name = "email";
            email_configs = singleton {
              to = config.constants.systemEmail;
              from = "${config.networking.hostName}@${config.constants.publicDomain}";
              smarthost = "127.0.0.1:2500";
              require_tls = false;
              send_resolved = true;
            };
          }
        ];
        inhibit_rules = singleton {
          source_matchers = singleton ''alertname="HostDown"'';
          target_matchers = singleton ''alertname=~"SystemdUnitFailed|SystemdUnitInactive|HttpProbeFailed|ScrapeDown"'';
          equal = singleton "host";
        };
      };
    in
    {
      sops.secrets = {
        alertmanager_telegram_token = {
          key = "alertmanager/telegram_bot_token";
          owner = "alertmanager";
          restartUnits = singleton "alertmanager.service";
        };
        alertmanager_telegram_chat_id = {
          key = "alertmanager/telegram_chat_id";
          restartUnits = singleton "alertmanager.service";
        };
      };

      # The chat ID is numeric in Alertmanager's schema. Substitute only the
      # placeholder at startup, keeping the actual value outside the Nix store.
      systemd.services.alertmanager = {
        wants = singleton "msmtpd.service";
        after = singleton "msmtpd.service";
        serviceConfig = {
          ExecStartPre = mkAfter (
            singleton (
              pkgs.writeShellScript "alertmanager-telegram-chat-id" /* bash */ ''
                set -euo pipefail
                chat_id="$(<"$CREDENTIALS_DIRECTORY/telegram_chat_id")"
                [[ "$chat_id" =~ ^-?[0-9]+$ ]] || { echo "Invalid Telegram chat ID" >&2; exit 1; }
                ${getExe' pkgs.gnused "sed"} "s/\"chat_id\":1/\"chat_id\":$chat_id/g" /tmp/alert-manager-substituted.yaml > /tmp/alert-manager-ready.yaml
                ${getExe' pkgs.coreutils "mv"} /tmp/alert-manager-ready.yaml /tmp/alert-manager-substituted.yaml
              ''
            )
          );
          LoadCredential = singleton "telegram_chat_id:${config.sops.secrets.alertmanager_telegram_chat_id.path}";
          DynamicUser = mkForce false;
          User = "alertmanager";
          Group = "alertmanager";
        };
      };

      users = {
        groups.alertmanager = { };

        users.alertmanager = {
          isSystemUser = true;
          group = "alertmanager";
        };
      };

      services.prometheus.alertmanager = {
        enable = true;
        listenAddress = "127.0.0.1";
        checkConfig = true;
        extraFlags = singleton "--data.retention=${notificationRetention}";
        webExternalUrl = config.mkTraefikServices.alertmanager.fullHostname;
        inherit configuration;
      };

      mkTraefikServices.alertmanager = {
        host = "127.0.0.1";
        port = config.services.prometheus.alertmanager.port;
        chain = [
          "chain-tailscale"
          "chain-authentik"
        ];
      };

      mkAuthentik.forwardAuthApps.alertmanager = {
        displayName = "Alertmanager";
        accessGroup = "admins";
        displayGroup = "Infrastructure";
      };

      mkObservability.hostMetrics.alertmanager.url = "http://127.0.0.1:${toString config.services.prometheus.alertmanager.port}/metrics";
    };
}
