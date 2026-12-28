{ config, lib, ... }:
let
  inherit (lib.attrsets) attrValues mapAttrsToList;
  inherit (lib.lists) head;
  inherit (lib.strings) concatStrings;
  inherit (config.nunix.ingress) tunnel;
  inherit (head (attrValues config.nunix.ingress.origin)) tcpForwards;
in
{
  # The edge side of the public ingress: HAProxy accepts public TCP on 80/443
  # and forwards it with PROXY protocol over the WireGuard tunnel to the origin
  # (see wireguard.nix).
  flake.modules.nixos.ingress-edge =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkIf mkMerge;
    in
    mkMerge [
      {
        services.haproxy = {
          enable = true;
          config = /* haproxy */ ''
            # HAProxy Configuration - serving only as a proxy for the homeserver, with rate limiting and connection limiting
            # Utilizes the PROXY protocol to pass the original client IP to the homeserver
            # requires the homeserver to be configured to accept the PROXY protocol on its ports
            global
              # note the systemd socket is used for the stats socket
              stats socket /run/haproxy/api.sock user haproxy group haproxy mode 660 level admin expose-fd listeners
              log stdout format raw local0 info

            defaults
              log  global
              mode tcp
              option  http-server-close
              timeout client 10s
              timeout connect 5s
              timeout server 10s
              maxconn 2000

            # --- HTTP (Port 80) Frontend ---
            frontend http-frontend
              bind *:80
              bind [::]:80 v6only
              option tcplog
              default_backend http-backend

              # IPv4 source addresses are mapped to IPv6 keys, so both families are tracked.
              stick-table type ipv6 size 1m expire 10m store conn_cur,conn_rate(10s),sess_rate(10s)
              tcp-request connection track-sc0 src
              acl too_many_conn sc0_conn_cur gt 40
              acl too_fast_conn sc0_conn_rate gt 80
              acl too_many_sess sc0_sess_rate gt 120
              tcp-request connection reject if too_many_conn || too_fast_conn || too_many_sess

            backend http-backend
              balance roundrobin
              server localserver ${tunnel.originIPv4}:80 check send-proxy-v2

            # --- HTTPS (Port 443) Frontend ---
            frontend https-frontend
              bind *:443
              bind [::]:443 v6only
              option tcplog
              default_backend https-backend

              # IPv4 source addresses are mapped to IPv6 keys, so both families are tracked.
              stick-table type ipv6 size 1m expire 10m store conn_cur,conn_rate(10s),sess_rate(10s)
              tcp-request connection track-sc0 src
              acl too_many_conn sc0_conn_cur gt 40
              acl too_fast_conn sc0_conn_rate gt 80
              acl too_many_sess sc0_sess_rate gt 120
              tcp-request connection reject if too_many_conn || too_fast_conn || too_many_sess

            backend https-backend
              balance roundrobin
              server localserver ${tunnel.originIPv4}:443 check send-proxy-v2

            ${concatStrings (
              mapAttrsToList (name: forward: /* haproxy */ ''
                # --- ${name} (Port ${toString forward.port}) ---
                frontend ${name}-frontend
                  bind *:${toString forward.port}
                  bind [::]:${toString forward.port} v6only
                  option tcplog
                  timeout client 5m
                  default_backend ${name}-backend

                  stick-table type ipv6 size 100k expire 10m store conn_cur,conn_rate(60s)
                  tcp-request connection track-sc0 src
                  tcp-request connection reject if { sc0_conn_cur gt 5 } || { sc0_conn_rate gt 30 }

                backend ${name}-backend
                  timeout server 5m
                  server origin ${tunnel.originIPv4}:${toString forward.originPort} send-proxy-v2

              '') tcpForwards
            )}
            # METRICS
            frontend metrics
              bind 127.0.0.1:8404
              mode http
              http-request use-service prometheus-exporter if { path /metrics }
              http-request deny
          '';
        };

        # The upstream unit reads /etc/haproxy.cfg and never changes with it, so a
        # deploy would keep the old config. Reload gracefully (USR2) when it changes.
        systemd.services.haproxy.reloadTriggers = singleton config.environment.etc."haproxy.cfg".source;

        mkObservabilityServices.haproxy = {
          units = singleton "haproxy.service";
          metrics.url = "http://127.0.0.1:8404/metrics";
        };

        mkObservability.inactiveAlertUnits = config.mkObservabilityServices.haproxy.units;

        networking.firewall.allowedTCPPorts = [
          80
          443
        ]
        ++ mapAttrsToList (_: forward: forward.port) tcpForwards;
      }

      # Feed HAProxy's connection log to CrowdSec when the host runs it.
      (mkIf config.services.crowdsec.enable {
        services.crowdsec = {
          hub.collections = singleton "crowdsecurity/haproxy";
          settings.acquisitions = singleton {
            source = "journalctl";
            journalctl_filter = singleton "_SYSTEMD_UNIT=haproxy.service";
            labels.type = "haproxy";
          };
        };
      })
    ];
}
