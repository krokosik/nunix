# Tiling desktop: Hyprland, DankMaterialShell and the dms greeter. Hosts import
# `tiling-desktop` explicitly; the NixOS aspect pushes the Home Manager one to users.
{ config, lib, ... }:
{
  flake.modules.nixos.tiling-desktop = {
    home-manager.sharedModules = lib.singleton config.flake.modules.homeManager.tiling-desktop;
  };
}
