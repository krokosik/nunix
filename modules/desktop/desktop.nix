{ config, ... }:
let
  hm = config.flake.modules.homeManager;
in
{
  flake.modules.nixos.desktop =
    { ... }:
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
        desktop-tailscale
        extra-users
        file-manager
        flatpak
        network-manager
        peripherals
        pipewire
        plymouth
        samba-mounts
        theme
        tlp
        voxtype
        wine
        localsend
      ];

      # Every user on a desktop host gets the shared desktop environment
      home-manager.sharedModules = with hm; [
        shared-desktop
        desktop-git
      ];

      services = {
        accounts-daemon.enable = true;
        printing.enable = true;
        upower.enable = true;
      };
    };
}
