{ config, ... }:
{
  flake.modules.nixos.lindbladian = {
    imports = [ ../../_legacy/hosts/lindbladian/configuration.nix ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "lindbladian";
}
