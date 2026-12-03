# User-level half of the tiling desktop: Hyprland config and DMS integration.
{
  flake.modules.homeManager.tiling-desktop = {
    imports = [ ./_home ];
  };
}
