{ inputs, ... }:
{
  flake.modules.nixos.deslop-please =
    { lib, pkgs, ... }:
    {
      environment.systemPackages = lib.lists.singleton inputs.deslop-please.packages.${pkgs.stdenv.hostPlatform.system}.default;
    };
}
