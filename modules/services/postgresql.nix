{ ... }:
{
  flake.modules.nixos.postgresql =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.attrsets) mapAttrs' mapAttrsToList nameValuePair;
      inherit (lib.lists) map singleton;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkIf mkMerge mkOverride;
      inherit (lib.options) mkOption;
      inherit (lib.strings) concatStringsSep replaceStrings;
      inherit (lib.types)
        attrsOf
        listOf
        str
        submodule
        ;
      svcs = config.mkPostgresServices;
      psqlExe = getExe' config.services.postgresql.package "psql";
    in
    {
      options.mkPostgresServices = mkOption {
        default = { };
        description = ''
          svcs that consume the shared native postgres instance with a
          sops-managed password. The helper provisions the db + role +
          rotation oneshot; the svc module is responsible for plumbing
          the password into its own env file and pointing the upstream
          service at 127.0.0.1:5432 (containers: `mkContainerServices.<n>.hostPorts`).
        '';
        type = attrsOf (
          submodule (
            { name, ... }:
            {
              options = {
                dbName = mkOption {
                  type = str;
                  default = replaceStrings (singleton "-") (singleton "_") name;
                  description = ''
                    Postgres database (and role) name. Defaults to the
                    attribute name with hyphens replaced by underscores
                    (paperless-ngx → paperless_ngx) so the role name is
                    a valid SQL identifier.
                  '';
                };
                consumerService = mkOption {
                  type = listOf str;
                  default = singleton "${config.virtualisation.oci-containers.backend}-${name}.service";
                  description = ''
                    Systemd units that consume this role and must wait
                    for the password rotation oneshot to complete. The
                    oneshot is wired with `before` and `wantedBy` on
                    every listed unit, so no consumer ever starts with
                    a stale password. Pass every unit that opens a
                    connection (e.g. paperless-ngx with
                    paperless-{web,scheduler,task-queue,consumer})
                    rather than trusting transitive ordering through a
                    single representative unit.
                  '';
                };
                secretName = mkOption {
                  type = str;
                  default = "${name}/db_password";
                  description = ''
                    sops secret name for the role's password. Defaults
                    to "<name>/db_password". Override only if the
                    secret already exists under a non-standard name.
                  '';
                };
                extraCommands = mkOption {
                  type = listOf str;
                  default = [ ];
                  description = ''
                    Extra SQL commands to run as the postgres superuser
                    after the role and database are created. Useful for
                    per-database extensions (e.g. pg_cron) or granting
                    privileges to other roles.
                  '';
                };
              };
            }
          )
        );
      };

      config = mkMerge [
        {
          mkObservability.inactiveAlertUnits = mkIf config.services.postgresql.enable (
            singleton config.systemd.services.postgresql.name
          );

          services.postgresql = {
            enable = true;
            package = pkgs.postgresql_17;
            # NixOS still listens on localhost with enableTCPIP disabled.
            enableTCPIP = false;

            # Peer auth for native services on the Unix socket; scram for TCP.
            # Rootless containers reach it through a pasta loopback forward
            # (`mkContainerServices.<n>.hostPorts`), arriving from 127.0.0.1.
            authentication = mkOverride 10 /* conf */ ''
              local all all                peer
              host  all all 127.0.0.1/32   scram-sha-256
              host  all all ::1/128        scram-sha-256
            '';
          };
        }

        (mkIf (svcs != { }) {
          sops.secrets = mapAttrs' (
            name:
            { secretName, ... }:
            nameValuePair secretName {
              owner = "postgres";
              restartUnits = singleton "${name}-db-password.service";
            }
          ) svcs;

          services.postgresql = {
            ensureDatabases = mapAttrsToList (_: { dbName, ... }: dbName) svcs;
            ensureUsers = mapAttrsToList (
              _:
              { dbName, ... }:
              {
                name = dbName;
                ensureDBOwnership = true;
              }
            ) svcs;
          };

          systemd.services = mapAttrs' (
            name: svc:
            let
              secretPath = config.sops.secrets.${svc.secretName}.path;
            in
            nameValuePair "${name}-db-password" {
              description = "Set ${name} postgres role password from sops secret";
              after = [
                "postgresql.service"
                "postgresql-setup.service"
              ];
              requires = singleton "postgresql.service";
              wants = [
                "postgresql-setup.service"
                "sops-install-secrets.service"
              ];
              wantedBy = svc.consumerService;
              before = svc.consumerService;
              # Skip the unit if sops hasn't decrypted *this specific*
              # secret yet (sops-install-secrets.service may report
              # success overall while a single entry failed — wrong age
              # key on file, blob shape changed upstream, etc.). Without
              # this guard the script below would cat a missing file,
              # send an empty password to ALTER USER, and silently lock
              # the svc out of its DB.
              unitConfig.ConditionPathExists = secretPath;
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = "postgres";
                Group = "postgres";
                LoadCredential = "password:${secretPath}";
              };
              script =
                /* bash */ ''
                  set -euo pipefail
                  password="$(<"$CREDENTIALS_DIRECTORY/password")"
                  if [[ -z "$password" || "$password" == *$'\n'* || "$password" == *$'\r'* ]]; then
                    echo "ERROR: PostgreSQL password for ${svc.dbName} must be a non-empty single line" >&2
                    exit 1
                  fi
                  # psql prompts twice and sends only the password verifier to PostgreSQL.
                  printf '%s\n' "$password" "$password" | ${psqlExe} --no-psqlrc --set=ON_ERROR_STOP=1 \
                    --command='\password ${svc.dbName}'
                ''
                + (concatStringsSep "\n" (
                  map (
                    cmd: "${psqlExe} --dbname=${svc.dbName} --tuples-only --no-align --command=\"${cmd}\""
                  ) svc.extraCommands
                ));
            }
          ) svcs;
        })
      ];
    };

  flake.modules.nixos.postgresql-backup =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkAfter mkIf;
      inherit (lib.strings) escapeShellArg;
      backupDir = config.services.postgresqlBackup.location;
      backupMount = config.fileSystems.${backupDir}.device;
      metricsDirectory = "/var/lib/${config.systemd.services.postgresqlBackup.serviceConfig.StateDirectory}";
    in
    {
      services = {
        # Back up the entire cluster, including roles and databases provisioned by
        # other services. The live PostgreSQL data directory remains on rpool.
        postgresqlBackup = {
          enable = true;
          backupAll = true;
          compression = "zstd";
          startAt = "*-*-* 01:15:00";
        };

        prometheus.exporters.node.extraFlags = mkIf config.mkObservability.enable (
          singleton "--collector.textfile.directory=${metricsDirectory}"
        );
      };

      systemd = {
        services.postgresqlBackup = {
          unitConfig.RequiresMountsFor = singleton backupDir;
          serviceConfig = {
            ExecStartPre = pkgs.writeShellScript "check-postgresql-backup-mount" /* bash */ ''
              if [ "$(${getExe' pkgs.util-linux "findmnt"} --noheadings --output SOURCE --target ${escapeShellArg backupDir})" != ${escapeShellArg backupMount} ]; then
                echo "Refusing PostgreSQL backup: ${backupDir} is not mounted from ${backupMount}" >&2
                exit 1
              fi
            '';
            StateDirectory = mkIf config.mkObservability.enable "postgresql-backup-metrics";
            StateDirectoryMode = mkIf config.mkObservability.enable "0755";
          };

          # ExecStartPost runs only after the native backup script successfully
          # renames the completed dump. Publish atomically and retain across boots.
          postStart = mkIf config.mkObservability.enable (mkAfter /* bash */ ''
            set -euo pipefail
            temporary="$(${getExe' pkgs.coreutils "mktemp"} --tmpdir="$STATE_DIRECTORY" .backup.XXXXXXXX)"
            trap '${getExe' pkgs.coreutils "rm"} --force "$temporary"' EXIT
            printf '# HELP postgresql_backup_last_success_timestamp_seconds Last successful cluster backup.\n# TYPE postgresql_backup_last_success_timestamp_seconds gauge\npostgresql_backup_last_success_timestamp_seconds{backup="cluster"} %s\n' \
              "$(${getExe' pkgs.coreutils "date"} +%s)" > "$temporary"
            ${getExe' pkgs.coreutils "chmod"} 0644 "$temporary"
            ${getExe' pkgs.coreutils "mv"} --force "$temporary" "$STATE_DIRECTORY/backup.prom"
          '');
        };

        # Create the directory before the first scheduled backup. The exporter can
        # read only the timestamp; database dumps retain their private permissions.
        tmpfiles.rules = mkIf config.mkObservability.enable (
          singleton "d ${metricsDirectory} 0755 postgres postgres - -"
        );
      };
    };
}
