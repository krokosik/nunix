{ inputs, ... }:
{
  flake.modules.nixos.flatpak =
    { lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = singleton inputs.nix-flatpak.nixosModules.nix-flatpak;

      services.flatpak = {
        enable = true;
        update.auto = {
          enable = true;
          onCalendar = "weekly";
        };
      };
    };

  flake.modules.homeManager.flatpak =
    { lib, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = singleton inputs.nix-flatpak.homeManagerModules.nix-flatpak;

      services.flatpak = {
        enable = true;
        update.auto = {
          enable = true;
          onCalendar = "weekly";
        };
      };
    };
}
