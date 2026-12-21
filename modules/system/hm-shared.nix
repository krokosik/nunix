# Aggregate Home Manager aspects replacing the legacy shared/private directories.
{ config, ... }:
let
  hm = config.flake.modules.homeManager;
in
{
  flake.modules.homeManager.shared-common.imports = [
    hm.agent-skills
    hm.home-manager-base
    hm.btop
    hm.fastfetch
    hm.fish
    hm.git-common
    hm.home-declutter
    hm.starship
    hm.xdg
  ];

  flake.modules.homeManager.shared-desktop.imports = [
    hm.desktop-apps
    hm.gparted
    hm.qbittorrent
    hm.officecraft-flatpak
    hm.solidcraft
    hm.ghostty
    hm.neovim
    hm.quiet-vt
    hm.vscodium
    hm.zen
  ];

  flake.modules.homeManager.private-desktop.imports = [
    hm.private-common
    hm.agent-hub-client
    hm.beeper
    hm.bluetooth-private
    hm.browse
    hm.gh
    hm.gitea-cli
    # hm.hindsight
    hm.litsearch
    hm.restic
    hm.syncthing
  ];
}
