# Services that only make sense on physical hardware (not VPS/VM/container).
{
  flake.modules.nixos.bare-metal =
    { config, lib, ... }:
    let
      inherit (lib.modules) mkIf;
      inherit (lib.strings) concatStringsSep;
      loopback = "127.0.0.1";
    in
    {
      # FIRMWARE UPDATES - FWUPD
      services.fwupd.enable = true;

      # Allow fwupd-refresh to restart if failed (after resume)
      systemd.services.fwupd-refresh = {
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = "20";
        };
        unitConfig = {
          StartLimitIntervalSec = 100;
          StartLimitBurst = 5;
        };
      };

      # SMARTMON
      services.smartd.enable = true;

      services.prometheus.exporters.smartctl = mkIf config.mkObservability.enable {
        enable = true;
        listenAddress = loopback;
      };

      # Scrape target is merged into the host metrics (attrsOf endpoint) as "host/smartctl".
      mkObservability.hostMetrics.smartctl = mkIf config.mkObservability.enable {
        url = "http://${loopback}:${toString config.services.prometheus.exporters.smartctl.port}/metrics";
        interval = "60s";
        labels = { };
      };
    };
}
