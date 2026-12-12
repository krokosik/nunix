{ config, lib, ... }:
let
  inherit (lib.lists) singleton;
  inherit (lib.modules) mkIf;
in
# Traefik's CrowdSec integration: the AppSec/LAPI bouncer plugin, and Traefik's
# access log as a CrowdSec data source.
mkIf (config.services.traefik.enable && config.services.crowdsec.enable) {
  services.crowdsec = {
    hub.collections = singleton "crowdsecurity/traefik";
    settings.acquisitions = singleton {
      source = "journalctl";
      journalctl_filter = singleton "_SYSTEMD_UNIT=traefik.service";
      labels.type = "traefik";
    };
  };

  # The bouncer middleware fails closed when CrowdSec is unreachable.
  systemd.services.traefik = {
    after = singleton "crowdsec.service";
    wants = singleton "crowdsec.service";
  };

  services.traefik = {
    staticConfigOptions = {
      experimental.plugins.crowdsec = {
        moduleName = "github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin";
        # 1.8.x implements CrowdSec's bot-detection challenge protocol.
        version = "v1.8.4";
      };
    };

    dynamicConfigOptions.http.middlewares = {

      middlewares-crowdsec-bouncer.plugin.crowdsec = {
        enabled = true;
        crowdsecAppsecEnabled = true;
        crowdsecAppsecHost = "127.0.0.1:7422";
        crowdsecAppsecFailureBlock = true;
        crowdsecAppsecUnreachableBlock = true;
        crowdsecLapiScheme = "http";
        crowdsecLapiHost = config.services.crowdsec.settings.config.api.server.listen_uri;
        crowdsecLapiKeyFile = config.sops.secrets.crowdsec_traefik_bouncer_key.path;
        clientTrustedIPs = [
          "127.0.0.0/8"
          "::1/128"
          "10.0.0.0/8"
          "172.16.0.0/12"
          "192.168.0.0/16"
          "100.64.0.0/10"
        ];
      };

    };
  };

  sops.secrets.crowdsec_traefik_bouncer_key = {
    key = "crowdsec/traefik_bouncer_key";
    mode = "0440";
    owner = config.users.users.crowdsec.name;
    group = config.users.users.traefik.group;
    restartUnits = [
      "traefik.service"
      "crowdsec.service"
    ];
  };
}
