{ config, ... }:
{
  flake.modules.nixos.server = {
    imports = with config.flake.modules.nixos; [
      common
      builder-cache
      locate
      msmtp
      neovim
      server-run0
      sshd
      server-tailscale
      server-git
    ];
  };
}
