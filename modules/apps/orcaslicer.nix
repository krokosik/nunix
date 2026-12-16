{
  flake.modules.nixos.orcaslicer = { lib, ... }: {
    services.flatpak.packages = lib.lists.singleton "com.orcaslicer.OrcaSlicer";
  };
}
