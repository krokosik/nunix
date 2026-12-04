{
  flake.modules.nixos.desktop-packages =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        gparted
        kdePackages.kdenlive
        qbittorrent
      ];

      programs = {
        brave.enable = true;

        moonlight-qt = {
          enable = true;
          capSysNice = false;
        };

        vlc = {
          enable = true;
          chromecast.openFirewall = false;
        };
      };
    };
}
