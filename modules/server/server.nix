{ config, ... }:
let
  inherit (config.flake.modules) nixos;
  hm = config.flake.modules.homeManager;
in
{
  flake.modules.nixos.server =
    { lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = with nixos; [
        common
        builder-cache
        msmtp
        neovim
        server-run0
        sshd
        server-tailscale
      ];

      home-manager.sharedModules = singleton hm.server-git;
    };
}
