{
  flake.modules.nixos.vlc.programs.vlc = {
    enable = true;
    chromecast.openFirewall = false;
  };
}
