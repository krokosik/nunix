# Metrics, logs, alerting and dashboards. The parts live in the sibling files
# as observability-<part> aspects; this one imports them all.
{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos.observability-stack =
    { config, ... }:
    {
      imports = [
        nixos.observability-victoriametrics
        nixos.observability-victorialogs
        nixos.observability-vmalert
        nixos.observability-vmagent
        nixos.observability-alertmanager
        nixos.observability-grafana
        nixos.observability-power
        nixos.observability-ingress
        nixos.observability-rules
      ];

      mkObservability.inactiveAlertUnits = [
        config.systemd.services.victoriametrics.name
        config.systemd.services.victorialogs.name
        config.systemd.services.vmalert-metrics.name
        config.systemd.services.vmalert-logs.name
        config.systemd.services.alertmanager.name
        config.systemd.services.grafana.name
      ];
    };
}
