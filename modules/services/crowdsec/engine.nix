{ config, lib, ... }:
let
  inherit (lib.attrsets) attrNames;
  inherit (lib.lists) length;
  inherit (lib.options) mkOption;
  inherit (lib.types) attrsOf submodule;
  flakeConfig = config;
  registry =
    description:
    mkOption {
      type = attrsOf (submodule { });
      default = { };
      inherit description;
    };
in
{
  options.nunix.crowdsec = {
    lapi = registry ''
      The host running the central CrowdSec LAPI, by inventory name. It gets
      the crowdsec-lapi aspect; agents connect to its crowdsec route.
    '';
    agents = registry ''
      Hosts running a CrowdSec agent, by inventory name. Each one gets the
      crowdsec-agent aspect, and the LAPI registers it as machine <host> with
      firewall bouncer <host>-bouncer.
    '';
  };

  # The CrowdSec security engine shared by every host: log processing, the
  # firewall bouncer and metrics. Import crowdsec-lapi (central LAPI) or
  # crowdsec-agent (reports to the central LAPI), not this aspect directly.
  # Proxies contribute their own acquisitions and collections where they are
  # configured (traefik/_rules/bouncer.nix, server/ingress/edge-proxy.nix).
  config.flake.modules.nixos.crowdsec =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      assertions = singleton {
        assertion = length (attrNames flakeConfig.nunix.crowdsec.lapi) == 1;
        message = "nunix.crowdsec.lapi must register exactly one LAPI host.";
      };

      services = {
        crowdsec = {
          enable = true;
          autoUpdateService = true;
          name = config.networking.hostName;

          hub.collections = [
            "crowdsecurity/sshd"
            "crowdsecurity/linux"
            "crowdsecurity/http-cve"
            "crowdsecurity/base-http-scenarios"
            "crowdsecurity/whitelist-good-actors"
          ];

          settings.acquisitions = singleton {
            source = "journalctl";
            journalctl_filter = singleton "_SYSTEMD_UNIT=sshd.service";
            labels.type = "syslog";
          };
        };

        crowdsec-firewall-bouncer = {
          enable = true;
          settings = {
            insecure_skip_verify = false;
            deny_action = "DROP";
            supported_decisions_types = singleton "ban";
          };
        };
      };

      # Upstream never restarts the bouncer, and it exits when the LAPI is
      # unreachable at startup (no network yet, LAPI host rebooting). Keep
      # retrying so the firewall does not stay unenforced until the next boot.
      systemd.services.crowdsec-firewall-bouncer = {
        startLimitIntervalSec = 0;
        serviceConfig = {
          Restart = "always";
          RestartSec = "30s";
        };
      };

      mkObservabilityServices.crowdsec = {
        units = [
          config.systemd.services.crowdsec.name
          config.systemd.services.crowdsec-firewall-bouncer.name
        ];
        metrics.url = "http://127.0.0.1:6060/metrics";
      };

      mkObservability.inactiveAlertUnits = config.mkObservabilityServices.crowdsec.units;
    };
}
