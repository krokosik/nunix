{ config, inputs, ... }:
let
  inherit (config.flake.modules) nixos;
  hm = config.flake.modules.homeManager;
in
{
  flake.modules.nixos.horus =
    { config, ... }:
    {
      imports = [
        nixos.computer-use

        inputs.nixos-hardware.nixosModules.lenovo-legion-15ach6h-nvidia
        nixos.media-share
        nixos.boot-limine
        nixos.hibernation
        nixos.bare-metal
        nixos.desktop
        nixos.tiling-desktop
        nixos.udmabuf
        # nixos.nvidia-fbcon-resolution
        # nixos.ncro
      ];
      hardware = {
        facter.reportPath = ./facter.json;
        nvidia.branch = "latest";
      };

      mkContainers.enable = true;
      desktop.podman.enable = true;

      desktop.windows.partition = {
        device = "/dev/disk/by-uuid/54E87E4BE87E2AFE";
        guid = "45957aa2-3cc2-4a30-a487-ecb327670d56";
      };

      boot = {
        initrd = {
          # we don't use nvidia gpu module, as we let nixos-hardware set the configs
          kernelModules = [
            "nvidia"
            "nvidia_modeset"
            "nvidia_uvm"
            "nvidia_drm"
          ];
        };
      };

      home-manager.sharedModules = [
        hm.blender
        hm.kdenlive
        hm.orcaslicer
        hm.rea
        hm.agent-workspace
        hm.hyprland-primary-monitor
        {
          desktop.hyprland.primaryMonitors = [
            "Dell Inc. DELL S2725QS 3H8D364"
            "BOE 0x0A1C"
          ];
        }
      ];

      home-manager.users.${config.nunix.self.user}.imports = [ hm.private-desktop ];

      system.stateVersion = "26.05";
    };
  nunix.hosts.horus = {
    tailscale = {
      ipv4 = "100.122.167.68";
      ipv6 = "fd7a:115c:a1e0::353a:a745";
    };
    hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGvaPAP0/qNC9NpC3qz7RSHpgT9+OcvAEWz9Y8q4QmCJ";
    userKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKw9/vuQetryM92flnnOazWpHJSfvK9am/JVmUiZLHsu krokosik@horus";
  };
  nunix.agentPeers.horus = { };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "horus";
}
