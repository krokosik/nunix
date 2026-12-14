{
  flake.modules.homeManager.blender =
    {
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
    in
    {
      home.packages = singleton pkgs.blender;

    };
}
