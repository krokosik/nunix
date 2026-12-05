{ inputs, config, ... }:
let
  flakeConfig = config;
in
{
  flake.modules.nixos.server-tailscale =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkForce mkIf;
    in
    {
      imports = singleton flakeConfig.flake.modules.nixos.tailscale;

      services = {
        tailscale = {
          authKeyFile = config.sops.secrets.tailscale_server_auth_key.path;
          extraUpFlags = [
            "--ssh"
            "--advertise-tags=tag:server"
          ];
        };

        crowdsec.settings = {
          config = {
            # Keep the existing hub, SQLite database and API credentials across the module rewrite.
            config_paths.data_dir = "/var/lib/crowdsec/state";
            db_config.use_wal = true;
          };

          # Never generate remediation decisions for authenticated tailnet peers.
          parsers.s02Enrich = singleton {
            name = "local/tailnet-whitelist";
            description = "Whitelist authenticated tailnet traffic";
            whitelist = {
              reason = "Tailnet peer";
              cidr = [
                "100.64.0.0/10"
                "fd7a:115c:a1e0::/48"
              ];
            };
          };
        };
      };

      systemd.services.tailscaled-autoconnect = {
        startLimitIntervalSec = mkForce 0;
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = "30s";
        };
      };

      # Remove the old module's generated parser link before loading its replacement.
      systemd.tmpfiles.rules = mkIf config.services.crowdsec.enable (
        singleton "r /etc/crowdsec/parsers/s02-enrich/*-parsers-s02-enrich.yaml"
      );

      sops.secrets.tailscale_server_auth_key = {
        sopsFile = "${inputs.my-secrets}/server/secrets.yaml";
        owner = "root";
        mode = "0400";
      };
    };
}
