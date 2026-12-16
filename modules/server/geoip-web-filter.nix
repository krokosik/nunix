{
  flake.modules.nixos.geoip-web-filter =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.options) mkOption;
      inherit (lib.types) listOf strMatching;
      inherit (lib.strings) escapeShellArgs concatMapStringsSep;
      inherit (lib.meta) getExe getExe';
      inherit (lib.modules) mkForce;
      lock = "/run/nftables/geoip-web-filter.lock";
      inherit (lib.lists)
        singleton
        concatMap
        unique
        length
        ;
      runner = "${getExe pkgs.python3} ${./_geoip-web-filter.py} --nft ${getExe pkgs.nftables} --countries ${escapeShellArgs config.geoipWebFilter.blockedCountries}";
    in
    {
      options.geoipWebFilter = {
        interfaces = mkOption {
          type = listOf (strMatching "[a-zA-Z0-9_.:-]+");
          default =
            let
              physicalInterfaces = unique (
                concatMap (controller: controller.unix_device_names or [ ]) (
                  config.hardware.facter.report.hardware.network_controller or [ ]
                )
              );
            in
            if length physicalInterfaces == 1 then physicalInterfaces else [ ];
          description = ''
            Public ingress interfaces subject to country filtering. Defaults to
            the single network-controller interface in facter. Hosts with several
            interfaces must select their public ingress interfaces explicitly.
          '';
        };
        blockedCountries = mkOption {
          type = listOf (strMatching "[A-Z]{2}");
          default = [
            "VN"
            "HK"
            "ID"
            "US"
            "BR"
            "IR"
            "MX"
            "CN"
            "TW"
            "JP"
            "SC"
            "KR"
          ];
          description = "ISO country codes blocked from public web ingress.";
        };
      };

      config = {
        assertions = [
          {
            assertion = config.geoipWebFilter.interfaces != [ ];
            message = "GeoIP web filtering requires geoipWebFilter.interfaces when facter does not identify exactly one network-controller interface.";
          }
          {
            assertion = config.geoipWebFilter.blockedCountries != [ ];
            message = "GeoIP web filtering requires blocked countries.";
          }
        ];
        networking.nftables.tables.geoip-web-filter = {
          family = "inet";
          content = /* nftables */ ''
            set blocked4 { type ipv4_addr; flags interval; auto-merge; }
            set blocked6 { type ipv6_addr; flags interval; auto-merge; }
            chain bootstrap {
              tcp dport { 80, 443 } counter drop
              udp dport 443 counter drop
            }
            chain prerouting {
              type filter hook prerouting priority -110; policy accept;
              iifname { ${
                concatMapStringsSep ", " (i: ''"${i}"'') config.geoipWebFilter.interfaces
              } } fib daddr type local jump web
            }
            chain web {
              ct direction reply return
              jump bootstrap
              ip saddr @blocked4 tcp dport { 80, 443 } counter drop
              ip6 saddr @blocked6 tcp dport { 80, 443 } counter drop
              ip saddr @blocked4 udp dport 443 counter drop
              ip6 saddr @blocked6 udp dport 443 counter drop
            }
          '';
        };

        # Load both sets with the tables. A missing cache leaves bootstrap in place.
        networking.nftables.flushRuleset = false;
        networking.nftables.ruleset = /* nftables */ ''
          include "/var/lib/geoip-web-filter/[s]ets.nft"
        '';

        systemd.tmpfiles.rules = singleton "d /var/lib/geoip-web-filter 0700 root root -";

        # NixOS reload replays ExecStart followed by ExecStartPost. Hold the
        # updater's lock from before nft reads the include through commit.
        systemd.services.nftables.serviceConfig.ExecReload =
          let
            inherit (config.systemd.services.nftables.serviceConfig) ExecStart ExecStartPost;
            reload = pkgs.writeShellScript "reload-nftables" /* bash */ ''
              set -e
              ${concatMapStringsSep "\n" (command: "${command}") ExecStart}
              ${ExecStartPost}
            '';
          in
          mkForce (singleton "${getExe' pkgs.util-linux "flock"} ${lock} ${reload}");

        systemd.services.geoip-web-filter-update = {
          description = "Refresh public web country blocklists";
          environment.SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
          wants = singleton "network-online.target";
          requires = singleton "nftables.service";
          after = [
            "network-online.target"
            "nftables.service"
          ];
          startLimitIntervalSec = 3600;
          startLimitBurst = 6;
          serviceConfig = {
            Restart = "on-failure";
            RestartSec = "2min";
            Type = "oneshot";
            ExecStart = "${runner} --lock ${lock}";
            ReadWritePaths = singleton "/run/nftables";
            StateDirectory = "geoip-web-filter";
            StateDirectoryMode = "0700";
            CapabilityBoundingSet = singleton "CAP_NET_ADMIN";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_NETLINK"
            ];
            TimeoutStartSec = "15min";
          };
        };

        systemd.timers.geoip-web-filter-update = {
          wantedBy = singleton "timers.target";
          # Retrigger the idle oneshot on policy changes.
          restartTriggers = singleton (pkgs.writeText "geoip-policy" runner);
          timerConfig = {
            OnActiveSec = "1s";
            AccuracySec = "1s";
            OnCalendar = "daily";
            Persistent = true;
          };
        };

        # Keep retrying after the fast retry budget expires, until first success.
        systemd.timers.geoip-web-filter-recover = {
          wantedBy = singleton "timers.target";
          timerConfig.OnCalendar = "hourly";
        };

        systemd.services.geoip-web-filter-recover = {
          description = "Retry missing GeoIP web ranges";
          unitConfig.ConditionPathExists = "!/var/lib/geoip-web-filter/sets.nft";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${getExe' pkgs.systemd "systemctl"} --no-block start geoip-web-filter-update.service";
          };
        };

        mkObservabilityServices.geoip-web-filter.units = singleton "geoip-web-filter-update.service";
      };
    };
}
