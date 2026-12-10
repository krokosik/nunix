{ config, inputs, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos.isis =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = [
        inputs.nixos-hardware.nixosModules.microsoft-surface-pro-intel
        nixos.tablet-mode
        nixos.media-share
        nixos.btop-intel-gpu
        nixos.boot-limine
        nixos.hibernation
        nixos.bare-metal
        nixos.desktop
        nixos.tiling-desktop
      ];

      hardware = {
        facter.reportPath = ./facter.json;
        microsoft-surface.kernelVersion = "stable";
      };

      extraUsers = singleton "guest";

      # Suspend on a short press, like a tablet lock button.
      services.logind.settings.Login.HandlePowerKey = "suspend";

      # Keep kernel builds within the tablet's memory budget.
      nix.settings = {
        max-jobs = 1;
        cores = 2;
      };

      home-manager.users.${config.nunix.self.user}.imports =
        singleton inputs.self.modules.homeManager.private-desktop;

      system.stateVersion = "26.05";
    };
  nunix.hosts.isis = {
    tailscale = {
      ipv4 = "100.91.232.49";
      ipv6 = "fd7a:115c:a1e0::fd2c:e832";
    };
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPt1+HyL2KLfuEfNmOsSciwfIWmJMrEUAgpHbwg6iyIF krokosik@isis";
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "isis";
}
