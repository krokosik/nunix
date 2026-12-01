{ config, ... }:
{
  flake.modules.nixos.lindbladian = {
    imports = [
      ../../_legacy/hosts/lindbladian/configuration.nix
      config.flake.modules.nixos.bare-metal
    ];
  };
  flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "lindbladian";
}
