{ inputs, ... }:
{
  flake.modules.nixos.deslop-please =
    { lib, pkgs, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      environment.systemPackages =
        singleton
          inputs.deslop-please.packages.${pkgs.stdenv.hostPlatform.system}.default;
    };
}
