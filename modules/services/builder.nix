# Remote builder: a flake-level registry of hosts running nix-grpc-daemon, the
# daemon aspect (contributed to each registered host), and client/cache aspects.
{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (lib.attrsets) attrValues mapAttrs;
  inherit (lib.lists) elem singleton;
  inherit (lib.modules) mkIf;
  inherit (lib.options) mkOption;
  inherit (lib.strings) concatStringsSep fileContents;
  inherit (lib.types)
    attrsOf
    int
    listOf
    port
    str
    submodule
    ;

  flakeConfig = config;
  certDir = "${inputs.my-secrets}/nix-grpc-store";

  builderType = submodule {
    options = {
      port = mkOption {
        type = port;
        default = 50051;
        description = "Port that nix-grpc-daemon listens on, at the host's Tailscale address.";
      };
      systems = mkOption {
        type = listOf (submodule {
          options = {
            system = mkOption {
              type = str;
              description = "System that clients may build on this builder.";
            };
            maxJobs = mkOption {
              type = int;
              description = "Number of concurrent builds for this system.";
            };
            supportedFeatures = mkOption {
              type = listOf str;
              default = [ ];
              description = "Features that builds for this system may require.";
            };
          };
        });
        default = [
          {
            system = "x86_64-linux";
            # The number of physical cores in the daemon host's facter report
            maxJobs = 14;
            supportedFeatures = [
              "nixos-test"
              "benchmark"
              "big-parallel"
              "kvm"
            ];
          }
          {
            system = "aarch64-linux";
            # Builds emulated through binfmt are slow and use a lot of memory, and they cannot use kvm
            maxJobs = 4;
            supportedFeatures = [
              "benchmark"
              "big-parallel"
            ];
          }
        ];
        description = "Systems this builder builds for, in the order clients try them.";
      };
      trustedClients = mkOption {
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
    };
  };
  aspects = {
    builder =
      { config, ... }:
      let
        me = flakeConfig.nunix.builders.${config.networking.hostName};
      in
      {
        imports = singleton "${inputs.nix-grpc-store}/nixos/server.nix";

        sops.secrets = {
          nix_grpc_store_tls_key = {
            key = "nix-grpc-store/tls_key";
            owner = "nix-grpc-daemon";
            restartUnits = singleton "nix-grpc-daemon.service";
          };

          # Sign builds made on this host so that servers accept them as substitutes
          nix_grpc_store_signing_key = {
            key = "nix-grpc-store/signing_key";
            restartUnits = singleton "nix-daemon.service";
          };
        };

        services.nix-grpc-daemon = {
          enable = true;
          listen = "${config.nunix.self.tailscale.ipv4}:${toString me.port}";
          # Trusted clients upload unsigned paths that they built themselves
          trustClients = true;
          tls = {
            certFile = "${certDir}/${config.networking.hostName}.crt";
            keyFile = config.sops.secrets.nix_grpc_store_tls_key.path;
            clientCaFile = "${certDir}/ca.crt";
          };
          # The first matching rule wins. Listing the shared certificate first means that
          # it can never match a trusted rule. Certificates that match no rule are denied.
          accessRules =
            singleton {
              cn = "read-only";
              role = "read-only";
            }
            ++ map (cn: {
              inherit cn;
              role = "trusted";
            }) me.trustedClients;
        };

        # Allow binding to the Tailscale address before tailscaled has assigned it
        systemd.sockets.nix-grpc-daemon.socketConfig.FreeBind = true;

        nix.settings.secret-key-files = singleton config.sops.secrets.nix_grpc_store_signing_key.path;
      };

    builder-client =
      { config, ... }:
      let
        inherit (config.networking) hostName;
        builders = flakeConfig.nunix.builders;
        trustedBuilders = lib.filterAttrs (_: builder: elem hostName builder.trustedClients) builders;
        etcPath = name: "/etc/${config.environment.etc.${name}.target}";
        daemonUrl = h: "grpc://${config.nunix.hosts.${h}.tailscale.ipv4}:${toString builders.${h}.port}";

        # Nix uses the URL as the name of a file that tracks build slots, so the URL
        # must stay under 255 bytes. That is why it points at short /etc paths instead
        # of the long store paths of the secrets input. Each system gets its own URL,
        # so that Nix tracks build slots and features separately for each entry.
        storeUrl =
          h:
          "${daemonUrl h}?"
          + concatStringsSep "&" [
            "ca-cert=${etcPath "nix-grpc-store/ca.crt"}"
            "client-cert=${etcPath "nix-grpc-store/client.crt"}"
            "client-key=${config.sops.secrets.nix_grpc_store_tls_key.path}"
            # If the daemon is unreachable, give up quickly so that Nix builds locally instead
            "connect-timeout=2"
          ];
        machines = lib.concatMap (
          h:
          map (s: {
            hostName = "${storeUrl h}&system=${s.system}";
            protocol = null;
            inherit (s) system maxJobs supportedFeatures;
          }) builders.${h}.systems
        ) (lib.attrNames trustedBuilders);
      in
      {
        imports = singleton "${inputs.nix-grpc-store}/nixos/client.nix";

        # Imports cannot depend on config, so the whole module is gated on the trusted list instead
        config = mkIf (lib.any (b: elem hostName b.trustedClients) (attrValues builders)) {
          programs.nix-grpc-store.enable = true;

          # The build hook runs as root. The user also reads the key to run builds
          # directly with `--store grpc://…`.
          sops.secrets.nix_grpc_store_tls_key = {
            key = "nix-grpc-store/tls_key";
            owner = config.nunix.self.user;
          };

          environment.etc = {
            "nix-grpc-store/ca.crt".source = "${certDir}/ca.crt";
            "nix-grpc-store/client.crt".source = "${certDir}/${hostName}.crt";
          };

          nix = {
            distributedBuilds = true;
            buildMachines = machines;
            settings = {
              builders-use-substitutes = true;
              # Substitute completed outputs before realising their build inputs.
              substituters = map storeUrl (lib.attrNames trustedBuilders);
              trusted-public-keys = singleton (fileContents "${certDir}/signing-key.pub");
            };
          };
        };
      };

    builder-cache =
      { config, ... }:
      let
        etcPath = name: "/etc/${config.environment.etc.${name}.target}";
        daemonUrl =
          h:
          "grpc://${config.nunix.hosts.${h}.tailscale.ipv4}:${toString flakeConfig.nunix.builders.${h}.port}";
      in
      {
        imports = singleton "${inputs.nix-grpc-store}/nixos/client.nix";

        # Servers only download store paths from the daemon, using one certificate that they share
        programs.nix-grpc-store.enable = true;

        sops.secrets.nix_grpc_store_read_only_key = {
          sopsFile = "${inputs.my-secrets}/server/secrets.yaml";
          key = "nix-grpc-store/read_only_key";
        };

        environment.etc = {
          "nix-grpc-store/ca.crt".source = "${certDir}/ca.crt";
          "nix-grpc-store/read-only.crt".source = "${certDir}/read-only.crt";
        };

        nix.settings = {
          substituters = map (
            h:
            "${daemonUrl h}?"
            + concatStringsSep "&" [
              "ca-cert=${etcPath "nix-grpc-store/ca.crt"}"
              "client-cert=${etcPath "nix-grpc-store/read-only.crt"}"
              "client-key=${config.sops.secrets.nix_grpc_store_read_only_key.path}"
              # If the daemon is unreachable, give up quickly and use the other caches
              "connect-timeout=2"
            ]
          ) (lib.attrNames flakeConfig.nunix.builders);
          trusted-public-keys = singleton (fileContents "${certDir}/signing-key.pub");
        };
      };
  };
in
{
  options.nunix.builders = mkOption {
    type = attrsOf builderType;
    default = { };
    description = "Hosts that run nix-grpc-daemon, by inventory name.";
  };

  # Provisioning view of the shared store registry. Keep it at the flake level
  # beside its source registry so callers do not depend on host module options.
  config.flake.nunix.grpcStore = {
    domain = flakeConfig.nunix.tailnetDomain;
    builders = mapAttrs (host: builder: {
      inherit (builder) trustedClients;
      tailscale = flakeConfig.nunix.hosts.${host}.tailscale;
    }) flakeConfig.nunix.builders;
  };

  # Collector: every registered builder gets the daemon
  config.flake.modules.nixos = lib.mkMerge [
    (mapAttrs (_: _: {
      imports = singleton config.flake.modules.nixos.builder;
    }) config.nunix.builders)
    aspects
  ];

}
