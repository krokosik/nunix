{
  flake.modules.nixos.wine =
    { lib, pkgs, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      environment.systemPackages = singleton pkgs.wineWow64Packages.stagingFull;
    };
}
