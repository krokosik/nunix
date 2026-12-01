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
    grpcStore = {
      host = mkOption {
        type = str;
        default = "lindbladian";
        description = "Inventory host that runs nix-grpc-daemon.";
      };
      port = mkOption {
        type = port;
        default = 50051;
        description = "Port that nix-grpc-daemon listens on, at the daemon host's Tailscale address.";
      };
      trustedHosts = mkOption {
        type = listOf str;
        default = [
          "horus"
          "isis"
        ];
        description = ''
          Desktops that send their builds to the daemon, each with a
          certificate of its own. Servers only download store paths from the
          daemon, using one certificate that they share.
        '';
      };
      url = mkOption {
        type = str;
        readOnly = true;
        default =
          let
            inherit (config.nunix) grpcStore hosts;
          in
          "grpc://${hosts.${grpcStore.host}.tailscale.ipv4}:${toString grpcStore.port}";
        description = "Address of the daemon, without query parameters.";
      };
    };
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
