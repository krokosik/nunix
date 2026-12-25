{ ... }:
{
  flake.modules.nixos.sure =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;
      inherit (lib.modules) mkBefore;
      inherit (lib.strings) removePrefix;
      redis = config.mkRedisServices.sure;
      route = config.mkTraefikServices.sure;
      oidc = config.mkAuthentik.oidcApps.sure;
      web = config.virtualisation.oci-containers.containers.sure;
      units = [
        config.mkContainerServices.sure.serviceUnit
        "podman-sure-worker.service"
      ];
    in
    {
      config = {
        # No native nixpkgs module: use the upstream image for web and Sidekiq.
        # Both containers share one rootless identity and the uploaded-file storage.
        mkContainerServices.sure = {
          uid = 2004;
          ctrUid = 1000;
          port = 3030;
          containerPort = 3000;
          extraGroups = singleton redis.group;
          hostPorts = [
            config.services.postgresql.settings.port
            2500
          ];
        };

        virtualisation.oci-containers.containers = {
          sure = {
            image = "ghcr.io/we-promise/sure:2026.12.9@sha256:e0b7770bfcbeb6ea02a9508bd53b12ee20822c1c43111c7e73a204210ab99d67";
            volumes = [
              "/var/lib/sure:/rails/storage"
              "${redis.socketDirectory}:${redis.socketDirectory}:ro"
            ];
            environmentFiles = singleton config.sops.templates."sure.env".path;
            environment = {
              SELF_HOSTED = "true";
              RAILS_ENV = "production";
              RAILS_ASSUME_SSL = "true";
              RAILS_FORCE_SSL = "true";
              APP_DOMAIN = removePrefix "https://" route.fullHostname;
              DB_HOST = "127.0.0.1";
              DB_PORT = toString config.services.postgresql.settings.port;
              POSTGRES_DB = config.mkPostgresServices.sure.dbName;
              POSTGRES_USER = config.mkPostgresServices.sure.dbName;
              REDIS_URL = redis.url;
              SMTP_ADDRESS = "127.0.0.1";
              SMTP_PORT = "2500";
              SMTP_TLS_ENABLED = "false";
              EMAIL_SENDER = config.programs.msmtp.accounts.default.from;
              AUTH_PROVIDERS_SOURCE = "yaml";
              AUTH_LOCAL_LOGIN_ENABLED = "false";
              AUTH_LOCAL_ADMIN_OVERRIDE_ENABLED = "false";
              AUTH_PASSKEY_LOGIN_ENABLED = "false";
              AUTH_JIT_MODE = "create_and_link";
              ONBOARDING_STATE = "closed";
              OIDC_ISSUER = oidc.issuerUrl;
              OIDC_REDIRECT_URI = "${route.fullHostname}/auth/openid_connect/callback";
              OIDC_BUTTON_LABEL = "Sign in with Authentik";
              AUTO_SYNC_TIMEZONE = config.time.timeZone;
            };
          };

          sure-worker = {
            inherit (web)
              image
              volumes
              environment
              environmentFiles
              extraOptions
              podman
              ;
            cmd = [
              "bundle"
              "exec"
              "sidekiq"
            ];
            dependsOn = singleton "sure";
          };
        };

        mkPostgresServices.sure.consumerService = units;

        mkRedisServices.sure = {
          database = 1;
          consumerService = units;
        };

        sops = {
          secrets = {
            "sure/secret_key_base".restartUnits = units;
            "sure/encryption_primary_key".restartUnits = units;
            "sure/encryption_deterministic_key".restartUnits = units;
            "sure/encryption_key_derivation_salt".restartUnits = units;
          };
          templates."sure.env" = {
            owner = "sure";
            restartUnits = units;
            content = /* conf */ ''
              SECRET_KEY_BASE=${config.sops.placeholder."sure/secret_key_base"}
              ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=${config.sops.placeholder."sure/encryption_primary_key"}
              ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=${
                config.sops.placeholder."sure/encryption_deterministic_key"
              }
              ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=${
                config.sops.placeholder."sure/encryption_key_derivation_salt"
              }
              POSTGRES_PASSWORD=${config.sops.placeholder."sure/db_password"}
              OIDC_CLIENT_ID=${config.sops.placeholder.${oidc.credentials.clientId.secretName}}
              OIDC_CLIENT_SECRET=${config.sops.placeholder.${oidc.credentials.clientSecret.secretName}}
            '';
          };
        };

        systemd.services = {
          podman-sure = {
            requires = singleton "sure-db-password.service";
            wants = singleton "msmtpd.service";
            after = [
              "sure-db-password.service"
              "msmtpd.service"
            ];
          };
          podman-sure-worker = {
            requires = singleton "sure-db-password.service";
            after = singleton "sure-db-password.service";
            # dependsOn orders container startup, not completion of migrations.
            preStart = mkBefore /* bash */ ''
              ${getExe pkgs.curl} --fail --silent --show-error \
                --retry 60 --retry-all-errors --retry-delay 2 --retry-max-time 180 \
                --max-time 5 --output /dev/null http://127.0.0.1:${toString route.port}/up
            '';
          };
        };

        mkAuthentik.oidcApps.sure = {
          displayName = "Sure";
          displayGroup = "Finance";
          accessGroup = "admins";
          redirectUris = singleton web.environment.OIDC_REDIRECT_URI;
        };

        mkTraefikServices.sure = {
          port = config.mkContainerServices.sure.port;
          public = true;
          chain = singleton "chain-no-auth";
        };

        mkObservabilityServices.sure = {
          inherit units;
          probes.public.url = "${route.fullHostname}/up";
        };

        mkObservability.inactiveAlertUnits = units;
      };
    };
}
