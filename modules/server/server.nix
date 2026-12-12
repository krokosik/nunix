{ config, ... }:
{
  flake.modules.nixos.server = {
    imports = with config.flake.modules.nixos; [
      common
      builder-cache
      msmtp
      neovim
      server-run0
      sshd
      server-tailscale
      server-git
    ];
  };
}
