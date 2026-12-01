{ config, ... }:
{
  flake.modules.nixos.anubis = {
    imports = [ ../../_legacy/hosts/anubis/configuration.nix ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "aarch64-linux" "anubis";
}
