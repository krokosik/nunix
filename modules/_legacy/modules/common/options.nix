{
  config,
  lib,
  ...
}:
let
  inherit (lib.types)
    bool
    listOf
    str
    strMatching
    ;
  inherit (lib.options) mkOption;
in
{
  options = {
    extraUsers = mkOption {
      type = listOf (strMatching "^[a-z_][a-z0-9_-]*$");
      default = [ ];
      description = ''
        Additional interactive users receiving the shared configuration.
        Each user requires a password hash under login_password_hashes/<username>
        in the host's encrypted secrets.yaml.
      '';
    };
    systemEmail = mkOption {
      type = str;
      default = "krokosik@pm.me";
      description = "Destination address for system email reports (e.g. root mail)";
    };
    publicDomain = mkOption {
      type = str;
      default = "krokosik.com";
      description = "Public domain name for the system, used for email and other services";
    };
    privateDomain = mkOption {
      type = str;
      default = "ts.${config.publicDomain}";
      description = "Internal domain name, automatically derived from publicDomain";
    };
  };
}
