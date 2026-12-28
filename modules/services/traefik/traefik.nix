{ ... }:
{
  flake.modules.nixos.traefik =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib.attrsets)
        attrValues
        mapAttrs
        mapAttrs'
        mapAttrsToList
        nameValuePair
        optionalAttrs
        ;
      inherit (lib.lists)
        any
        elem
        filter
        singleton
        ;
      inherit (lib.strings) concatStringsSep removePrefix;
      inherit (lib.modules) mkForce mkIf mkMerge;
      inherit (lib.options) mkOption;
      inherit (lib.types)
        attrsOf
        bool
        listOf
        nullOr
        port
        str
        submodule
        ;
      cfg = config.services.traefik;
      # Middlewares that put a route behind the CrowdSec AppSec bouncer.
      bouncerMiddlewares = [
        "middlewares-crowdsec-bouncer"
        "chain-authentik"
        "chain-no-auth"
      ];
    in
    {
      # Imports cannot be conditional.
      imports = [
        ./_rules
        ./_logs.nix
      ];

      options.mkTraefikServices = mkOption {
        type = attrsOf (
          let
            outerConfig = config;
          in
          submodule (
            { name, config, ... }:
            {
              options = {
                port = mkOption {
                  type = port;
                  default = null;
                  description = ''
                    Host port to bind the traefik service to.
                  '';
                };
                host = mkOption {
                  type = str;
                  default = "localhost";
                  description = ''
                    Host address to where the traefik service is bound.
                  '';
                };
                subdomain = mkOption {
                  type = str;
                  default = name;
                  description = ''
                    Subdomain to bind the traefik service to. Defaults to the attribute name.
                  '';
                };
                public = mkOption {
                  type = bool;
                  default = false;
                  description = ''
                    Whether the traefik service is public-facing (routed via public domain) or internal-only (binds to private domain). Defaults to false (internal-only).
                  '';
                };
                chain = mkOption {
                  type = listOf str;
                  default = singleton "chain-authentik";
                  description = ''
                    Specify a list of middlewares to apply to the traefik router. Defaults to [ "chain-authentik" ].
                  '';
                };
                botChallenge = mkOption {
                  type = bool;
                  default = false;
                  description = ''
                    Whether CrowdSec AppSec serves its bot-detection challenge to browsers on this
                    route. Requires the CrowdSec bouncer in the chain. Leave false for routes used
                    by API or app clients, which cannot solve the challenge.
                  '';
                };
                tlsOptions = mkOption {
                  type = nullOr str;
                  default = null;
                  description = ''
                    Name of a `tls.options` entry for this router, for example one that requires
                    client certificates. Null keeps the entry point's defaults.
                  '';
                };
                fullHostname = mkOption {
                  type = str;
                  readOnly = true;
                  description = ''
                    Full hostname of the traefik service. Automatically derived from the subdomain and public/private domain options.
                  '';
                };
              };

              config = {
                fullHostname = "https://${config.subdomain}.${
                  if config.public then outerConfig.constants.publicDomain else outerConfig.constants.privateDomain
                }";
              };
            }
          )
        );
        default = { };
        description = ''
          Traefik service configuration. Each entry creates a traefik router/service pair. The domain
          is automatically derived from the attribute name and the public/private domain options and
          always bound to websecure: https://<name>.<publicDomain|privateDomain> -> http://<host>:<port>
        '';
      };

      # Merging unconditional and conditional config requires merge, since implicit
      # config cannot coexist with explicit config (needed for mkIf).
      config = mkMerge [
        {
          assertions = mapAttrsToList (name: svc: {
            assertion = !svc.botChallenge || any (m: elem m bouncerMiddlewares) svc.chain;
            message = "mkTraefikServices.${name}.botChallenge needs the CrowdSec bouncer in its chain (one of: ${concatStringsSep ", " bouncerMiddlewares}).";
          }) config.mkTraefikServices;

          # Local clients (blackbox probes, server-side fetches) cannot solve the bot
          # challenge. Over the public path they leave through the home uplink and
          # return through the edge under the home IP, where repeated unsolved
          # challenges ban it. Send them straight to this Traefik over loopback,
          # which the CrowdSec bouncer trusts (_rules/bouncer.nix).
          networking.hosts =
            let
              challenged = map (svc: removePrefix "https://" svc.fullHostname) (
                filter (svc: svc.botChallenge) (attrValues config.mkTraefikServices)
              );
            in
            mkIf (challenged != [ ]) {
              "127.0.0.1" = challenged;
              "::1" = challenged;
            };

          mkObservabilityServices.traefik = {
            units = singleton config.systemd.services.traefik.name;
            metrics.url = "http://127.0.0.1:8000/metrics";
          };

          mkObservability = {
            repeatedErrorUnits = mkIf cfg.enable config.mkObservabilityServices.traefik.units;

            inactiveAlertUnits = mkIf cfg.enable config.mkObservabilityServices.traefik.units;
          };

          services.traefik = {
            enable = true;

            staticConfigOptions = {
              global = {
                checkNewVersion = false;
                sendAnonymousUsage = false;
              };

              # 2. ENTRYPOINTS & PROXY PROTOCOL
              entryPoints = {
                web = {
                  address = ":80";
                  http.redirections.entryPoint = {
                    to = "websecure";
                    scheme = "https";
                    permanent = true;
                  };
                  forwardedHeaders.trustedIPs = [
                    "10.0.0.0/8"
                    "100.64.0.0/10"
                  ]; # Local & Tailscale
                };
                websecure = {
                  address = ":443";
                  http3 = true;
                  forwardedHeaders.trustedIPs = [
                    "10.0.0.0/8"
                    "100.64.0.0/10"
                  ];
                  http.tls = {
                    certResolver = "cfResolver";
                    domains = singleton {
                      main = "${config.constants.publicDomain}";
                      sans = [
                        "*.${config.constants.publicDomain}"
                        "*.${config.constants.privateDomain}"
                      ];
                    };
                  };
                };
                traefik = {
                  address = ":8000";
                };
              };

              api = {
                dashboard = true;
                insecure = false;
              };

              # LET'S ENCRYPT (CLOUDFLARE)
              certificatesResolvers.cfResolver.acme = {
                dnsChallenge = {
                  provider = "cloudflare";
                  resolvers = [
                    "1.1.1.1:53"
                    "1.0.0.1:53"
                  ];
                  propagation = {
                    delayBeforeChecks = 120;
                    disableChecks = true;
                  };
                };
              };

              # METRICS & LOGGING
              metrics.prometheus = {
                entryPoint = "traefik";
                addEntryPointsLabels = true;
                addRoutersLabels = true;
                addServicesLabels = true;
                buckets = [
                  0.05
                  0.1
                  0.3
                  1.2
                  5.0
                ];
              };

              log = {
                level = "INFO";
              };
              accessLog = {
                format = "json";
                bufferingSize = 100;
                fields.headers = {
                  defaultMode = "drop";
                  names = {
                    User-Agent = "keep";
                    Referer = "keep";
                  };
                };
              };
            };

            dynamicConfigOptions.http = {
              services = mapAttrs' (
                name: svc:
                nameValuePair "${name}-svc" {
                  loadBalancer.servers = singleton { url = "http://${svc.host}:${toString svc.port}"; };
                }
              ) config.mkTraefikServices;

              routers =
                (mapAttrs (
                  name: svc:
                  {
                    rule = "Host(`${svc.subdomain}.${
                      if svc.public then config.constants.publicDomain else config.constants.privateDomain
                    }`)";
                    entryPoints = singleton "websecure";
                    service = "${name}-svc";
                    middlewares = svc.chain;
                  }
                  // optionalAttrs (svc.tlsOptions != null) {
                    tls = cfg.staticConfigOptions.entryPoints.websecure.http.tls // {
                      options = svc.tlsOptions;
                    };
                  }
                ) config.mkTraefikServices)
                // {
                  traefik-dashboard = {
                    rule = "Host(`traefik.${config.constants.privateDomain}`)";
                    entryPoints = singleton "websecure";
                    service = "api@internal";
                    middlewares = singleton "chain-authentik";
                  };
                };
            };
          };

        }

        (mkIf cfg.enable {
          systemd.services.traefik = {
            wants = singleton "network-online.target";
            after = [
              "network-online.target"
              "systemd-resolved.service"
            ];
            startLimitIntervalSec = mkForce 0;
            serviceConfig = {
              EnvironmentFile = config.sops.templates."traefik_cloudflare.env".path;
              Restart = mkForce "always";
              RestartSec = "30s";
            };
          };

          sops = {
            secrets = {
              cf_dns_api_token.key = "cf/dns_api_token";
              cf_zone_api_token.key = "cf/zone_api_token";
              cf_email.key = "cf/email";
            };
            templates."traefik_cloudflare.env" = {
              content = /* bash */ ''
                CF_DNS_API_TOKEN=${config.sops.placeholder.cf_dns_api_token}
                CF_ZONE_API_TOKEN=${config.sops.placeholder.cf_zone_api_token}
                CLOUDFARE_EMAIL=${config.sops.placeholder.cf_email}
              '';

              owner = config.users.users.traefik.name;
              restartUnits = singleton "traefik.service";
            };
          };

          mkAuthentik.forwardAuthApps.traefik = {
            displayName = "Traefik";
            host = "https://traefik.${config.constants.privateDomain}";
          };
        })
      ];

    };
}
