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

      programs.obsidian = {
        enable = true;
        # Electron 45.4.1 crashes on opening vaults (NixOS/nixpkgs#595024).
        package = pkgs.obsidian.override { electron = pkgs.electron_43; };
        cli.enable = true;
      };
    };
}
