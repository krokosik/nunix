# Constants aspect: shared values readable from every module class
# (NixOS: config.constants, Home Manager: config.constants).
{
  flake.modules.generic.constants =
    { lib, ... }:
    let
      publicDomain = "krokosik.com";
    in
    {
      options.constants = lib.mkOption {
        type = lib.types.attrsOf lib.types.unspecified;
        default = { };
        description = "Fleet-wide constants shared by NixOS and Home Manager.";
      };

      config.constants = {
        systemEmail = "krokosik@pm.me";
        inherit publicDomain;
        privateDomain = "ts.${publicDomain}";
        tailnetDomain = "chimp-qilin.ts.net";
      };
    };
}
