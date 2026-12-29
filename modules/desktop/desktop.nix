{ config, ... }:
{
  flake.modules.nixos.desktop =
    { lib, ... }:
    {
      imports = with config.flake.modules.nixos; [
        common
        builder-client
        nix-build-credentials
        dev
        comma
        avahi
        bluetooth
        kdeconnect
        dsearch
        dcal
        aptos
        brightness
        brave
        moonlight
        vlc
        desktop-git
        desktop-tailscale
        extra-users
        file-manager
        flatpak
        network-manager
        peripherals
        pipewire
        plymouth
        podman
        samba-mounts
        theme
        tlp
        voxtype
        windows-partition
        wine
        localsend
      ];

      # Every user on a desktop host gets the shared desktop environment
      home-manager.sharedModules = lib.singleton config.flake.modules.homeManager.shared-desktop;

      services = {
        accounts-daemon.enable = true;
        printing.enable = true;
        upower.enable = true;
      };
    };
}
