{ config, inputs, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos.osiris =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkForce;
    in
    {
      imports = [
        (import ./_tv inputs)
        inputs.nixos-hardware.nixosModules.common-pc-ssd
        inputs.nixflix.nixosModules.default
        inputs.niks3.nixosModules.default
        nixos.btop-intel-gpu
        nixos.intel-gpu
        nixos.boot
        nixos.zfs
        nixos.postgresql
        nixos.traefik
        nixos.authentik
        nixos.authentik-flows
        nixos.authentik-google
        nixos.crowdsec
        nixos.geoipupdate
        nixos.ip2location
        nixos.nfs
        nixos.storage-backups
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
        nixos.observability-stack
        nixos.hindsight-server
        nixos.bare-metal
        nixos.server
        nixos.ingress-wireguard
      ];
      hardware.facter.reportPath = ./facter.json;

      home-manager.users.${config.nunix.self.user}.imports =
        singleton inputs.self.modules.homeManager.private-common;

      mkAuthentik.google.enable = true;
      mkContainers.enable = true;

      services = {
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

      mkIngressWireguard = {
        enable = true;
        role = "origin";
        peerPublicKey = "W2u4RPtVhqDZVuEKUwr5ogPneM/5BLSwNeU96kiFuDM=";
      };

      boot.zfs.extraPools = singleton "tank";

      # SWAP (ZRAM)
      zramSwap.enable = true;

      system.stateVersion = "26.05";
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
