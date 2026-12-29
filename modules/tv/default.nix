{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos.tv.imports = [
    nixos.avahi
    nixos.tv-apps
    nixos.tv-audio
    nixos.tv-nm-stub
    nixos.bluetooth-system
    nixos.kdeconnect
    nixos.tv-theme
    nixos.tv-power
    nixos.tv-session
    nixos.tv-user
  ];
}
