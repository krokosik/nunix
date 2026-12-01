# Hindsight agent memory: the database and the tailnet route live here, the API
# runs on the GPU host (hosts/<nunix.hindsight.host>/hindsight.nix). Keeping the
# banks in this cluster puts them under the nightly postgresqlBackup dumps.
{ config, lib, ... }:
let
  inherit (lib.lists) singleton;
  inherit (lib.modules) mkOverride;
  inherit (config.nunix) hindsight hosts;
  db = config.mkPostgresServices.hindsight.dbName;
  apiAddress = hosts.${hindsight.host}.tailscale;
in
{
  # The API host and the secrets script find the database through
  # nunix.hindsight.databaseHost, so it must name the host that imports this.
  assertions = singleton {
    assertion = hindsight.databaseHost == config.networking.hostName;
    message = "nunix.hindsight.databaseHost must be ${config.networking.hostName}, which holds the Hindsight database.";
  };

  # No local consumer unit: the role password is set once PostgreSQL is up.
  mkPostgresServices.hindsight = {
    dbName = hindsight.database;
    consumerService = singleton "multi-user.target";
    extraCommands = singleton "CREATE EXTENSION IF NOT EXISTS vector;";
  };

  services.postgresql = {
    extensions = ps: singleton ps.pgvector;

    # Same priority as the base rules in postgresql.nix, so the lines merge
    # instead of one block replacing the other. Only the API host may reach
    # this database over the tailnet; WireGuard encrypts the transport.
    authentication = mkOverride 10 /* conf */ ''
      host  ${db} ${db} ${apiAddress.ipv4}/32   scram-sha-256
      host  ${db} ${db} ${apiAddress.ipv6}/128  scram-sha-256
    '';
  };

  mkTraefikServices = {
    # Agents authenticate with the API key, so no browser login here.
    hindsight = {
      host = apiAddress.ipv4;
      inherit (hindsight) port;
      chain = singleton "chain-tailscale";
    };

    # The web UI holds the API key server-side, so authentik gates it.
    hindsight-ui = {
      host = apiAddress.ipv4;
      port = hindsight.controlPlanePort;
      chain = [
        "chain-tailscale"
        "chain-authentik"
      ];
    };
  };

  mkAuthentik.forwardAuthApps.hindsight-ui = {
    displayName = "Hindsight";
    accessGroup = "admins";
    displayGroup = "Infrastructure";
    iconUrl = "https://raw.githubusercontent.com/vectorize-io/hindsight/v1.3.0/hindsight-control-plane/public/icon-512.png";
  };
}
