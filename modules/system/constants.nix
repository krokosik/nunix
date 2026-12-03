# Constants aspect: shared values readable from every module class
# (NixOS: config.constants, Home Manager: config.constants).
{ config, lib, ... }:
let
  inherit (lib.options) mkOption;
  inherit (lib.types) str;
  flakeConfig = config;
in
{
  options.nunix.tailnetDomain = mkOption {
    type = str;
    readOnly = true;
    internal = true;
    default = "chimp-qilin.ts.net";
    description = "Fleet Tailscale DNS domain.";
  };

  config.flake.modules.generic.constants =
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
        inherit (flakeConfig.nunix) tailnetDomain;
      };
    };
}
