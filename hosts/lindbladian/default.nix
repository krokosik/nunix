{ config, inputs, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos.lindbladian =
    { config, lib, ... }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkForce;
    in
    {
      imports = [
        inputs.nixos-hardware.nixosModules.common-cpu-intel-cpu-only
        inputs.nixos-hardware.nixosModules.common-gpu-nvidia-nonprime
        inputs.nixos-hardware.nixosModules.common-pc-ssd
        nixos.sunshine
        nixos.fleet-ci
        nixos.mathematica
        nixos.boot-limine
        # nixos.hindsight-worker
        nixos.bare-metal
        nixos.desktop
        nixos.tiling-desktop
        nixos.dsearch-indexer
        nixos.litsearch-convert
        # nixos.ncro
      ];

      desktop.windows.partition = {
        device = "/dev/disk/by-uuid/40A886D1A886C53E";
        guid = "2fa87be4-5c65-11ee-94c6-c44e12b486e6";
      };

      extraUsers = singleton "lab";

      desktop.sambaMounts.allUsers = true;

      boot = {
        initrd.kernelModules = [
          "nvidia"
          "nvidia_modeset"
          "nvidia_uvm"
          "nvidia_drm"
        ];

        # support building for anubis
        binfmt.emulatedSystems = singleton "aarch64-linux";
      };

      hardware = {
        facter.reportPath = ./facter.json;

        graphics = {
          enable = true;
          enable32Bit = true;
        };

        nvidia = {
          modesetting.enable = true;
          open = true;
          branch = "latest";
        };
      };

      stylix.image = mkForce ../../wallpapers/wallpaper_thz.jpg;

      home-manager.users.${config.nunix.self.user} =
        { config, ... }:
        {
          imports = [
            inputs.self.modules.homeManager.private-desktop
            inputs.self.modules.homeManager.rea
            inputs.self.modules.homeManager.computer-use
            inputs.self.modules.homeManager.agent-workspace
            inputs.self.modules.homeManager.dcal-export
          ];

          # Obsidian reads the calendar from the vault
          services.dcal-export = {
            enable = true;
            outputFile = "${config.xdg.userDirs.documents}/vault/SYSTEM/CALENDAR/events.json";
          };
        };

      services = {
        # COMPUTER USE ACCESSIBILITY
        gnome.at-spi2-core.enable = true;
      };

      system.stateVersion = "26.05";
    };
  nunix.hosts.lindbladian = {
    user = "wkrokosz";
    tailscale = {
      ipv4 = "100.72.103.81";
      ipv6 = "fd7a:115c:a1e0::792c:6752";
    };
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICKQ6w8k1Jk8JMK+QZXYgu57e+OChXEoHFiPt7T8PEcE wkrokosz@lindbladian";
  };
  nunix.workstations.lindbladian = { };
  nunix.agentHub.host = "lindbladian";
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "lindbladian";
}
