{
  flake.modules.nixos.firewall =
    { config, ... }:
    {
      networking = {
        firewall = {
          enable = true;

          # Tailscale and NetworkManager WireGuard can alter packet marks, making strict
          # reverse-path checks drop VPN replies arriving on the physical interface.
          checkReversePath = if config.networking.networkmanager.enable then "loose" else "strict";
        };

        nftables.enable = true;
      };

      # Optimization: Prevent systemd from waiting for the network to come online
      # (Optional but recommended for faster boot with VPNs)
      systemd.network.wait-online.enable = false;
      boot.initrd.systemd.network.wait-online.enable = false;
    };
}
