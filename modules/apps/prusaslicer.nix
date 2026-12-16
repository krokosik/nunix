{
  flake.modules.nixos.prusaslicer = { lib, ... }: {
    services.flatpak.packages = lib.lists.singleton "com.prusa3d.PrusaSlicer";
  };
}
