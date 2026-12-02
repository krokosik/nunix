# Aggregate Home Manager aspects replacing the legacy shared/private directories.
{ config, ... }:
let
  hm = config.flake.modules.homeManager;
in
{
  flake.modules.homeManager.shared-common.imports = [
    hm.home-manager-base
    hm.btop
    hm.fastfetch
    hm.fish
    hm.git-common
    hm.home-declutter
    hm.starship
    hm.xdg
  ];
}
