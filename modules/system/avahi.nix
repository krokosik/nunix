{
  flake.modules.nixos.avahi = {
    ## AVAHI
    services.avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
    };
  };
}
