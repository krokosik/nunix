{
  flake.modules.nixos.tiling-desktop =
    {
      config,
      pkgs,
      ...
    }:
    {
      programs.hyprland = {
        enable = true;
        package = pkgs.hyprland;
        portalPackage = pkgs.xdg-desktop-portal-hyprland;
        withUWSM = true;

        xwayland.enable = true;
      };

      services.displayManager.defaultSession = "hyprland-uwsm";

      environment.sessionVariables.UWSM_SILENT_START = "1";
    };
}
