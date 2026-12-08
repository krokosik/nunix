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
        packages = [
          # Keep Flathub's --persist=. and isolated home for Parsec's hardcoded state paths.
          "com.parsecgaming.parsec"
          "org.inkscape.Inkscape"
          "com.github.tchx84.Flatseal"
        ];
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
      inherit (lib.modules) mkOptionDefault;
    in
    {
      imports = singleton inputs.nix-flatpak.homeManagerModules.nix-flatpak;

      services.flatpak = {
        enable = true;
        remotes = mkOptionDefault (singleton {
          name = "artcraft-oci";
          location = "https://getartcraft.com/artcraft-oci.flatpakrepo";
        });
        update.auto.enable = true;
      };
    };
}
