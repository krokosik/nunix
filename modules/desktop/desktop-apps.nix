{ config, ... }:
{
  flake.modules.homeManager.desktop-apps =
    { lib, pkgs, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = singleton config.flake.modules.homeManager.flatpak;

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

      programs.obsidian = {
        enable = true;
        # Electron 45.4.1 crashes on opening vaults (NixOS/nixpkgs#595024).
        package = pkgs.obsidian.override { electron = pkgs.electron_43; };
        cli.enable = true;
      };
    };
}
