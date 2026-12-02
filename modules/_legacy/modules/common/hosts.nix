{ config, lib, ... }:
let
  inherit (lib.options) mkOption;
  inherit (lib.types)
    attrsOf
    listOf
    nullOr
    port
    str
    submodule
    ;
in
{
  options.nunix = {
    hindsight = {
      host = mkOption {
        type = str;
        default = "lindbladian";
        description = "Inventory host that runs the Hindsight API, next to its GPU for embeddings.";
      };
      port = mkOption {
        type = port;
        default = 8888;
        description = "Port that the Hindsight API listens on, at the API host's Tailscale address.";
      };
      controlPlanePort = mkOption {
        type = port;
        default = 9999;
        description = "Port that the Hindsight web UI listens on, at the API host's Tailscale address.";
      };
      databaseHost = mkOption {
        type = str;
        default = "osiris";
        description = "Inventory host whose PostgreSQL (with backups) stores the memory banks.";
      };
      database = mkOption {
        type = str;
        default = "hindsight";
        description = "PostgreSQL database and role on the database host.";
      };
      url = mkOption {
        type = str;
        readOnly = true;
        default = "https://hindsight.${config.constants.privateDomain}";
        description = "Tailnet-only URL of the API, routed by Traefik on the database host.";
      };
    };
  };

}
