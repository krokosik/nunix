{ config, ... }:
{
  flake.modules.nixos.isis = {
    imports = [ ../../_legacy/hosts/isis/configuration.nix ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "isis";
}
