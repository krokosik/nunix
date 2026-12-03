# Workstation: a desktop with a GPU that serves the fleet. Registering one makes it
# a remote builder and gives it CAD and the VoxType whisper-server.
{
  config,
  lib,
  options,
  ...
}:
let
  inherit (lib.attrsets) mapAttrs;
  inherit (lib.lists) singleton;
  inherit (lib.options) mkOption;
  inherit (lib.types) attrsOf submodule;
in
{
  options.nunix.workstations = mkOption {
    type = attrsOf (submodule {
      options.builder = mkOption {
        type = options.nunix.builders.type.nestedTypes.elemType;
        default = { };
        description = "Remote builder settings of this workstation.";
      };
    });
    default = { };
    description = "Workstations by inventory name.";
  };

  config = {
    nunix.builders = mapAttrs (_: w: w.builder) config.nunix.workstations;

    flake.modules.nixos = mapAttrs (_: _: {
      imports = with config.flake.modules.nixos; [
        cad
        voxtype-server
      ];
    }) config.nunix.workstations;
  };
}
