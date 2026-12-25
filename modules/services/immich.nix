{ inputs, ... }:
{
  flake.modules.nixos.immich =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkDefault mkIf;
      oidc = config.mkAuthentik.oidcApps.immich;
    in
    {
      # Immich's Unix socket client always selects database 0.
      assertions = singleton {
        assertion = config.mkRedisServices.immich.database == 0;
        message = "Immich's Redis socket client requires mkRedisServices.immich.database = 0.";
      };

      # ==========================================
      # IMMICH CONFIGURATION
      # ==========================================
      services = {
        immich = {
          enable = true;
          # Stable OpenEXR currently fails to build (nixpkgs#599382).
          package = pkgs.immich // {
            machine-learning =
              inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.immich-machine-learning;
          };

          # Enable all devices
          accelerationDevices = null;

          redis = {
            enable = false;
            host = config.mkRedisServices.immich.socketPath;
          };

          machine-learning = {
            enable = true;
            environment = {
              MACHINE_LEARNING_WORKERS = "1";
              MACHINE_LEARNING_WORKER_TIMEOUT = "120";
            };
          };

          settings = {
            server.externalDomain = config.mkTraefikServices.immich.fullHostname;
            newVersionCheck.enabled = false;
            oauth = {
              enabled = true;
              clientId._secret = config.sops.secrets.${oidc.credentials.clientId.secretName}.path;
              clientSecret._secret = config.sops.secrets.${oidc.credentials.clientSecret.secretName}.path;
              issuerUrl = oidc.issuerUrl;
              buttonText = "Authentik";
            };
          };
        };

        postgresql = {
          extensions = ps: with ps; singleton vectorchord;
          initdbArgs = singleton "--data-checksums";
        };
      };

      mkAuthentik.oidcApps.immich = {
        displayName = "Immich";
        displayGroup = "Apps";
        accessGroup = "family";
        launchUrl = "${config.mkTraefikServices.immich.fullHostname}/auth/login?autoLaunch=1";
        redirectUris = [
          "${config.mkTraefikServices.immich.fullHostname}/auth/login"
          "${config.mkTraefikServices.immich.fullHostname}/user-settings"
          "app.immich:///oauth-callback"
        ];
        logoutMethod = "backchannel";
        logoutUri = "${config.mkTraefikServices.immich.fullHostname}/api/oauth/backchannel-logout";
      };

      systemd.services.immich-server.unitConfig.RequiresMountsFor =
        singleton config.services.immich.mediaLocation;

      mkPostgresServices.immich = { };

      # Preserve this installation's Redis identity when adopting the shared helper.
      mkRedis.instanceName = mkDefault "immich";

      mkRedisServices.immich = {
        database = 0;
        consumerService = singleton "immich-server.service";
      };

      mkTraefikServices.immich = {
        public = true;
        chain = singleton "chain-no-auth";
        port = config.services.immich.port;
      };

      mkObservabilityServices.immich = {
        units = singleton "immich-server.service";
        probes.public = {
          url = "${config.mkTraefikServices.immich.fullHostname}/api/server/ping";
        };
      };

      mkObservability.inactiveAlertUnits = mkIf config.services.immich.enable config.mkObservabilityServices.immich.units;
    };
}
