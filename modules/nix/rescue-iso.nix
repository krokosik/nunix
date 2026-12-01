{ inputs, ... }:
let
  rescueIso = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [ ../_legacy/iso/rescue.nix ];
  };
in
{
  perSystem =
    { system, lib, ... }:
    {
      packages = lib.optionalAttrs (system == "x86_64-linux") {
        rescue-iso = rescueIso.config.system.build.isoImage;
      };
    };
}
