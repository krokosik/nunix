{ config, ... }:
{
  flake.modules.nixos.common = {
    imports = [
      config.flake.modules.nixos.observability
      config.flake.modules.nixos.oci-containers
      config.flake.modules.nixos.niks3
      config.flake.modules.nixos.tz-locale
      config.flake.modules.nixos.timesyncd
      config.flake.modules.nixos.smartmon
      config.flake.modules.nixos.run0
      config.flake.modules.nixos.resolved
      config.flake.modules.nixos.packages
      config.flake.modules.nixos.dev
      config.flake.modules.nixos.env
      config.flake.modules.nixos.comma
      config.flake.modules.nixos.avahi
      config.flake.modules.nixos.firewall
      config.flake.modules.nixos.sops
      config.flake.modules.nixos.ssh
      config.flake.modules.nixos.users
      config.flake.modules.nixos.nix
      config.flake.modules.nixos.home-manager
      config.flake.modules.nixos.fwupd
    ];
  };
}
