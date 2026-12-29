{ config, inputs, ... }:
let
  inherit (config.flake.modules) nixos;
  hm = config.flake.modules.homeManager;
  inherit (config.nunix) ingress;
in
{
  flake.modules.nixos.osiris =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkForce;
      inherit (lib.strings) escapeShellArg;
      postgresBackupDir = config.services.postgresqlBackup.location;
      immichMediaDir = config.services.immich.mediaLocation;
    in
    {
      imports = [

        nixos.tv
        inputs.nixos-hardware.nixosModules.common-pc-ssd
        inputs.nixflix.nixosModules.default
        inputs.niks3.nixosModules.default
        nixos.btop-intel-gpu
        nixos.intel-gpu
        nixos.boot
        nixos.zfs
        nixos.postgresql
        nixos.redis
        nixos.traefik
        nixos.authentik
        nixos.authentik-flows
        nixos.authentik-google
        nixos.geoipupdate
        nixos.nfs
        nixos.postgresql-backup
        nixos.restic-proton
        nixos.garage
        nixos.niks3-server
        nixos.actualbudget
        nixos.bentopdf
        nixos.convertx
        nixos.homepage
        nixos.immich
        nixos.livesync
        nixos.nixflix
        nixos.psitransfer
        nixos.splitpro
        nixos.sure
        nixos.finance-ingest
        nixos.splitpro-sync
        nixos.observability-stack
        # nixos.hindsight-server
        nixos.bare-metal
        nixos.server
      ];
      hardware.facter.reportPath = ./facter.json;

      mkAuthentik.google.enable = true;
      mkContainers.enable = true;

      services = {
        restic.backups.proton = {
          repository = "rclone:proton:Backups/${config.networking.hostName}/postgresql";
          paths = [
            postgresBackupDir
            "${immichMediaDir}/library"
            "${immichMediaDir}/upload"
            "${immichMediaDir}/profile"
          ];
          timerConfig = {
            OnCalendar = "*-*-* 03:00:00";
            Persistent = true;
          };
          backupPrepareCommand = /* bash */ ''
            set -e
            ${getExe' pkgs.util-linux "mountpoint"} --quiet ${escapeShellArg postgresBackupDir}
            ${getExe' pkgs.util-linux "mountpoint"} --quiet ${escapeShellArg immichMediaDir}
          '';
        };

        # Unused SSD with pending/reallocated sectors; not part of either ZFS pool.
        smartd.devices = singleton {
          device = "/dev/disk/by-id/ata-M.2_SSD_512GB_D5BISP31202103";
          options = "-d ignore";
        };

        prometheus.exporters.smartctl.extraFlags = [
          "--smartctl.scan-device-type=by-id"
          "--smartctl.device-exclude=^ata-M[.]2_SSD_512GB_D5BISP31202103$"
        ];
      };

      systemd.services.restic-backups-proton = {
        after = singleton "postgresqlBackup.service";
        unitConfig.RequiresMountsFor = [
          postgresBackupDir
          immichMediaDir
        ];
      };

      mkObservability = {
        enable = true;
        central = true;
        monitoredUnits = [
          "victoriametrics.service"
          "victorialogs.service"
          "vmalert-metrics.service"
          "vmalert-logs.service"
          "alertmanager.service"
          "grafana.service"
          "vmagent.service"
          "vlagent.service"
          "systemd-journal-upload.service"
          "postgresql.service"
        ];
      };

      networking = {
        hostId = "aec20762"; # head --bytes=4 /dev/urandom | od --address-radix=none --format=x4
        useNetworkd = true;
      };

      # CrowdSec's hub setup and the VPN endpoint check need a usable uplink.
      # Ignore Wi-Fi and virtual interfaces when determining network readiness.
      systemd.network.wait-online = {
        enable = mkForce true;
        extraArgs = [
          "--interface=enp2s0:routable"
          "--ipv4"
          "--dns"
        ];
      };

      boot.zfs.extraPools = singleton "tank";

      # The ADATA IM2P33F3A rpool NVMe hung (I/O timeout, controller reset) and
      # returned checksum errors under load; disable APST to rule out power-state bugs.
      boot.kernelParams = [
        "nvme_core.default_ps_max_latency_us=0"
        # Cap the ARC at 4 GiB so it stops pushing service memory into swap;
        # metadata still fits and tank's media gains little from caching.
        "zfs.zfs_arc_max=${toString (4 * 1024 * 1024 * 1024)}"
      ];

      # SWAP (ZRAM)
      zramSwap.enable = true;

      home-manager.users.${config.nunix.self.user}.imports = [ hm.private-common ];

      services.finance-ingest = {
        port = ingress.origin.osiris.tcpForwards.smtp.originPort;
        allowedSources = singleton ingress.tunnel.edgeIPv4;
      };

      services.splitpro-sync = {
        since = "2027-01-01";
        # SplitPro's category keys (its src/lib/category.ts; a section name means its "other") to
        # Sure categories. Unmapped ones keep the bank transaction's category.
        categoryMap = {
          entertainment = "Entertainment";
          games = "Entertainment";
          movies = "Entertainment";
          music = "Entertainment";
          sports = "Sports & Fitness";
          food = "Food & Drink";
          diningOut = "Food & Drink";
          groceries = "Groceries";
          liquor = "Going Out";
          home = "Home Improvement";
          electronics = "Shopping";
          furniture = "Home Improvement";
          supplies = "Shopping";
          maintenance = "Home Improvement";
          mortgage = "Mortgage / Rent";
          rent = "Mortgage / Rent";
          pets = "Shopping";
          services = "Services";
          clothing = "Shopping";
          gifts = "Gifts & Donations";
          insurance = "Insurance";
          medical = "Healthcare";
          taxes = "Taxes";
          travel = "Travel";
          bicycle = "Transportation";
          bus = "Transportation";
          train = "Train";
          car = "Transportation";
          fuel = "Transportation";
          hotel = "Travel";
          parking = "Transportation";
          plane = "Travel";
          taxi = "Taxi";
          utilities = "Utilities";
          cleaning = "Services";
          electricity = "Utilities";
          gas = "Utilities";
          internet = "Internet";
          trash = "Trash";
          phone = "Utilities";
          water = "Utilities";
        };
      };

      system.stateVersion = "26.05";
    };
  nunix.crowdsec.lapi.osiris = { };
  nunix.ingress.origin.osiris = {
    publicKey = "luBECxE+b9Wuck66WXQdwzfRzUvlHqu8/goArANV+HU=";
    # Mail for finance-ingest; services.finance-ingest listens on originPort.
    tcpForwards.smtp = {
      port = 25;
      originPort = 2525;
    };
  };
  nunix.hosts.osiris = {
    tailscale = {
      ipv4 = "100.100.250.77";
      ipv6 = "fd7a:115c:a1e0::ec3a:fa4d";
    };
    hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICe/ngBcMq4U617INsnKl/8aNqp+zqRe/QmE+cVrfuyL";
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID7sOgLyyDNodmu4kHYGbFWfKhYIQYRIxBRCBaPTD2vU krokosik@osiris";
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "osiris";
}
