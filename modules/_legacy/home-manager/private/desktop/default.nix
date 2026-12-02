{ inputs, ... }:
{
  imports = [
    ../common
    ./beeper.nix
    ./bluetooth.nix
    ./browse.nix
    ./gh.nix
    ./gitea-cli.nix
    inputs.self.modules.homeManager.hindsight
    ./restic.nix
    ./syncthing.nix
    ./zotero.nix
  ];

}
