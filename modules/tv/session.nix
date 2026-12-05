{
  flake.modules.nixos.tv-session =
    {
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
    in
    {
      services = {
        desktopManager.plasma6.enable = true;
        displayManager = {
          sddm = {
            enable = true;
            wayland.enable = true;
          };
          sessionPackages = singleton pkgs.kdePackages.plasma-bigscreen;
          defaultSession = "plasma-bigscreen-wayland";
          autoLogin = {
            enable = true;
            user = "tv";
          };
        };
      };

      environment.systemPackages = with pkgs.kdePackages; [
        plasma-bigscreen
        # Bigscreen imports plasma-nm's QML module even without NetworkManager.
        plasma-nm
      ];
    };
}
