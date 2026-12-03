{ ... }:
{
  flake.modules.nixos.niks3-server =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;
      inherit (lib.modules) mkIf;
    in
    {
      sops.secrets = {
        niks3_api_token = {
          owner = "niks3";
          restartUnits = singleton "niks3.service";
        };
        niks3_signing_key = {
          key = "niks3/signing_key";
          owner = "niks3";
          restartUnits = singleton "niks3.service";
        };
      };

      mkGarageBucket.niks3 = { };

      services.niks3 = {
        enable = true;
        apiTokenFile = config.sops.secrets.niks3_api_token.path;
        signKeyFiles = singleton config.sops.secrets.niks3_signing_key.path;
        cacheUrl = "https://niks3.${config.constants.privateDomain}";
        serverUrl = "https://niks3.${config.constants.privateDomain}";
        readProxy.enable = true;
        # Garage runs on this host: reach its S3 API on loopback, not through
        # Traefik, which can take a minute to restart during a switch.
        s3 = {
          endpoint = config.services.garage.settings.s3_api.api_bind_addr;
          # Presigned upload URLs go to remote clients, so they keep the TLS route.
          publicUrl = config.mkTraefikServices.garage.fullHostname;
          bucket = config.mkGarageBucket.niks3.bucketName;
          region = config.services.garage.settings.s3_api.s3_region;
          useSSL = false;
          bucketLookup = "path";
          accessKeyFile = config.mkGarageBucket.niks3.accessKeyFile;
          secretKeyFile = config.mkGarageBucket.niks3.secretKeyFile;
        };
        gc = {
          enable = true;
          olderThan = "360h"; # 15 days
        };
      };

      mkTraefikServices.niks3 = {
        host = "127.0.0.1";
        port = 5751;
        chain = singleton "chain-tailscale";
      };

      # niks3 uploads nix-cache-info at startup and exits if S3 is unreachable.
      # Garage is Type=simple, so `after` alone does not mean it listens yet:
      # also wait until its S3 port answers at all, any HTTP status.
      systemd.services.niks3 = {
        after = singleton config.systemd.services.garage.name;
        wants = singleton config.systemd.services.garage.name;
        serviceConfig.ExecStartPre = singleton "${getExe pkgs.curl} --silent --output /dev/null --max-time 5 --retry 10 --retry-delay 2 --retry-connrefused --retry-all-errors http://${config.services.niks3.s3.endpoint}/";
      };

      mkObservability.inactiveAlertUnits = mkIf config.services.niks3.enable (
        singleton config.systemd.services.niks3.name
      );
    };
}
