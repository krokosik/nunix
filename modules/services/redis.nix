{ ... }:
{
  flake.modules.nixos.redis =
    { config, lib, ... }:
    let
      inherit (lib.attrsets) genAttrs mapAttrsToList;
      inherit (lib.lists)
        length
        map
        singleton
        unique
        ;
      inherit (lib.modules) mkIf mkMerge;
      inherit (lib.options) mkOption;
      inherit (lib.strings) removeSuffix;
      inherit (lib.types)
        attrsOf
        ints
        listOf
        str
        strMatching
        submodule
        ;
    in
    {
      options.mkRedis.instanceName = mkOption {
        type = strMatching "[a-zA-Z0-9][a-zA-Z0-9_-]*";
        default = "shared";
        description = "Native Redis instance name; retain an existing name to preserve its socket and state.";
      };

      options.mkRedisServices = mkOption {
        default = { };
        description = "Logical databases and consuming units on one shared socket-only Redis instance.";
        type = attrsOf (
          submodule (
            { name, ... }:
            {
              options = {
                database = mkOption {
                  type = ints.unsigned;
                  description = "Stable, unique logical database number, within the native Redis databases limit.";
                };
                consumerService = mkOption {
                  type = listOf str;
                  default = singleton "${config.virtualisation.oci-containers.backend}-${name}.service";
                  description = "Units granted socket access and ordered after the shared Redis instance.";
                };
                socketDirectory = mkOption {
                  type = str;
                  readOnly = true;
                  default = "/run/redis-${config.mkRedis.instanceName}";
                  description = "Runtime directory to bind-mount read-only into containers.";
                };
                socketPath = mkOption {
                  type = str;
                  readOnly = true;
                  default = config.services.redis.servers.${config.mkRedis.instanceName}.unixSocket;
                  description = "Unix socket clients connect to on the shared instance.";
                };
                url = mkOption {
                  type = str;
                  readOnly = true;
                  default = "unix://${config.mkRedisServices.${name}.socketPath}?db=${
                    toString config.mkRedisServices.${name}.database
                  }";
                  description = "Redis Unix socket URL selecting this service's logical database.";
                };
                group = mkOption {
                  type = str;
                  readOnly = true;
                  default = config.services.redis.servers.${config.mkRedis.instanceName}.group;
                  description = "Socket access group, also used by mkContainerServices.<name>.extraGroups.";
                };
                serviceUnit = mkOption {
                  type = str;
                  readOnly = true;
                  default = "redis-${config.mkRedis.instanceName}.service";
                  description = "Systemd unit providing the shared Redis instance.";
                };
              };
            }
          )
        );
      };

      config = {
        assertions = [
          {
            assertion =
              let
                databases = mapAttrsToList (_: svc: svc.database) config.mkRedisServices;
              in
              length databases == length (unique databases);
            message = "mkRedisServices: every service must use a distinct logical database number.";
          }
        ]
        ++ mapAttrsToList (name: svc: {
          assertion = svc.database < config.services.redis.servers.${config.mkRedis.instanceName}.databases;
          message = "mkRedisServices.${name}.database exceeds the shared Redis instance's databases limit.";
        }) config.mkRedisServices;

        services.redis.servers = mkIf (config.mkRedisServices != { }) {
          ${config.mkRedis.instanceName} = {
            enable = true;
            port = 0;
            openFirewall = false;
            unixSocketPerm = 660;
          };
        };

        systemd.services = mkMerge (
          mapAttrsToList (
            _: svc:
            genAttrs (map (removeSuffix ".service") svc.consumerService) (_: {
              requires = singleton svc.serviceUnit;
              after = singleton svc.serviceUnit;
              partOf = singleton svc.serviceUnit;
              serviceConfig.SupplementaryGroups = singleton svc.group;
            })
          ) config.mkRedisServices
        );

        mkObservability.inactiveAlertUnits = unique (
          mapAttrsToList (_: svc: svc.serviceUnit) config.mkRedisServices
        );
      };
    };
}
