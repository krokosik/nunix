{
  flake.modules.nixos.common = {
    imports = [ ../_legacy/modules/common ];
  };
}
