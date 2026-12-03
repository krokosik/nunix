{ inputs, ... }:
{
  flake.modules.nixos.comma =
    { lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = singleton inputs.nix-index-database.nixosModules.default;
      programs = {
        nix-index.enable = true; # Enables command-not-found
        nix-index-database.comma.enable = true; # Enables comma
      };
    };
}
