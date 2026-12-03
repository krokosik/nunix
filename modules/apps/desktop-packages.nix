{
  flake.modules.nixos.desktop-packages =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        gparted
        kdePackages.kdenlive
        vlc
        qbittorrent
      ];
    };
}
