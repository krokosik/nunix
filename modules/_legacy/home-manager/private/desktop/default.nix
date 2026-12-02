{ inputs, ... }:
{
  imports = [
    inputs.self.modules.homeManager.private-common
    ./beeper.nix
    inputs.self.modules.homeManager.bluetooth-private
    ./browse.nix
    ./gh.nix
    ./gitea-cli.nix
    inputs.self.modules.homeManager.hindsight
    ./restic.nix
    ./syncthing.nix
    ./zotero.nix
  ];

}
