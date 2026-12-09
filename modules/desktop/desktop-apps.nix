{ lib, config, ... }:
let
  inherit (lib.lists) singleton;
in
{
  flake.modules.homeManager.desktop-apps =
    { pkgs, ... }:
    {

      home.packages = with pkgs; [
        imv
        mpv
        libreoffice
        localsend
        mattermost-desktop
        pinta
        proton-vpn
        zoom-us
      ];

      services.flatpak.packages = [
        "com.parsecgaming.parsec"
        "org.inkscape.Inkscape"
        "com.github.tchx84.Flatseal"
      ];

      programs.obsidian = {
        enable = true;
        # Electron 45.4.1 crashes on opening vaults (NixOS/nixpkgs#595024).
        package = pkgs.obsidian.override { electron = pkgs.electron_43; };
        cli.enable = true;
      };
    };

  flake.modules.homeManager.artcraft-flatpak-remote =
    { lib, ... }:
    let
      inherit (lib.modules) mkOptionDefault;
    in
    {
      imports = singleton config.flake.modules.homeManager.flatpak;

      services.flatpak.remotes = mkOptionDefault (singleton {
        name = "artcraft-oci";
        location = "https://getartcraft.com/artcraft-oci.flatpakrepo";
      });
    };

  flake.modules.homeManager.officecraft-flatpak = {
    imports = singleton config.flake.modules.homeManager.artcraft-flatpak-remote;

    services.flatpak.packages =
      map
        (name: {
          appId = "ai.storyteller.${name}";
          origin = "artcraft-oci";
        })
        [
          "wordcraft"
          "deckcraft"
          "gridcraft"
        ];
  };

  flake.modules.homeManager.solidcraft-flatpak =
    { lib, ... }:
    let
      inherit (lib.modules) mkOptionDefault;
    in
    {
      imports = singleton config.flake.modules.homeManager.flatpak;

      services.flatpak = {
        remotes = mkOptionDefault (singleton {
          name = "solidcraft";
          location = "https://docs.solidcraft.io/flatpak/solidcraft.flatpakrepo";
        });
        packages = singleton {
          appId = "io.tangencylabs.solidcraft";
          origin = "solidcraft";
        };
      };

    };
}
