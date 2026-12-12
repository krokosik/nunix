{ inputs, ... }:
{
  flake.modules.nixos.splitpro =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      cfg = config.services.split-pro;
      route = config.mkTraefikServices.splitpro;
      oidc = config.mkAuthentik.oidcApps.splitpro;
      secret = name: config.sops.secrets.${name}.path;
      unit = "split-pro.service";
    in
    {
      imports = singleton inputs.split-pro.nixosModules.default;

      # Uses the module defaults for the database: a local `split-pro` database and role with peer
      # authentication over the Unix socket, plus pg_cron. The data comes from the container's
      # `splitpro` database, renamed by hand when switching from Docker.
      services.split-pro = {
        enable = true;
        url = route.fullHostname;
        defaultHomepage = "/balances";
        currency.rateProvider = "nbp";
        email.enableInvites = false;

        auth = {
          secretFile = secret "nextauth_secret";
          authentik = {
            issuer = oidc.issuerUrl;
            clientIdFile = secret oidc.credentials.clientId.secretName;
            clientSecretFile = secret oidc.credentials.clientSecret.secretName;
          };
        };

        # Keep the VAPID key pair from the container, so that existing push subscriptions keep working.
        pushNotifications = {
          email = "krokosik@pm.me";
          publicKey = "BBCQQPBEJLoWKY3QL3JPfBgKb_1zP5K-dHt2C5OOlc8KI9dDyHVV00uG0Z2o7IUE4TowfCMxQZq0uTZPL3SFmlM";
          privateKeyFile = secret "webpush_private_key";
        };
      };

      # Next.js shuts down gracefully on SIGTERM, then exits with 143 on purpose
      # (next/dist/server/lib/start-server.js), which systemd counts as a failed
      # stop. TODO: move into the upstream module (nix/module.nix).
      systemd.services.split-pro.serviceConfig.SuccessExitStatus = 143;

      mkAuthentik.oidcApps.splitpro = {
        displayName = "SplitPro";
        displayGroup = "Finance";
        accessGroup = "users";
        iconUrl = "https://raw.githubusercontent.com/krokosik/split-pro/main/public/logo_circle.png";
        launchUrl = "${route.fullHostname}/auth/signin";
        redirectUris = singleton "${route.fullHostname}/api/auth/callback/authentik";
        logoutUri = "${route.fullHostname}/api/auth/signout";
      };

      sops.secrets = {
        nextauth_secret = {
          key = "splitpro/nextauth_secret";
          restartUnits = singleton unit;
        };
        webpush_private_key = {
          key = "splitpro/webpush_private_key";
          restartUnits = singleton unit;
        };
      };

      mkTraefikServices.splitpro = {
        host = cfg.host;
        port = cfg.port;
        public = true;
        chain = singleton "chain-no-auth";
        botChallenge = true;
      };

      mkObservabilityServices.splitpro = {
        units = singleton unit;
        probes.public.url = route.fullHostname;
      };

      mkObservability.inactiveAlertUnits = config.mkObservabilityServices.splitpro.units;
    };
}
