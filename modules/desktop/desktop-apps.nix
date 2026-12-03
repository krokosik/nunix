{ inputs, ... }:
{
  flake.modules.homeManager.desktop-apps =
    { pkgs, ... }:
    {
      home.packages = with pkgs; [
        brave
        imv
        mpv
        libreoffice
        localsend
        mattermost-desktop
        moonlight-qt
        pinta
        proton-vpn
        zoom-us
      ];

      programs.obsidian = {
        enable = true;
        # TEMPORARY: see the nixpkgs-obsidian input in flake.nix.
        package =
          (import inputs.nixpkgs-obsidian {
            inherit (pkgs.stdenv.hostPlatform) system;
            inherit (pkgs) config;
          }).obsidian;
        cli.enable = true;
      };
    };
}
