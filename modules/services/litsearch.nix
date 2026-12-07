# Literature search over the Obsidian vault. litsearch-server runs `lit serve`
# (models, index, vault watcher, HTTP API) on the GPU host; litsearch is the
# client and agent skill in private-desktop.
{ config, inputs, ... }:
let
  inherit (config.flake.modules) nixos;

  litsearch = {
    # Inventory host that runs the server.
    host = "lindbladian";
    # Port at that host's Tailscale address.
    port = 18090;
    # "cpu" uses the stock cached onnxruntime. "cuda" adds the CUDA binary cache
    # and builds from a cudaSupport nixpkgs (see system/cuda.nix); no rebuild.
    device = "cuda";
    # Inventory hosts allowed to reach the server over the tailnet.
    clients = [
      "horus"
      "isis"
      "lindbladian"
    ];
    # Obsidian vault directory inside the documents directory.
    vaultName = "vault";
  };
  cuda = litsearch.device == "cuda";
in
{
  config.flake.modules.nixos.litsearch-server =
    {
      config,
      cudaPkgs ? null,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs optionalAttrs;
      inherit (lib.lists) concatMap optional singleton;
      inherit (lib.meta) getExe;
      inherit (config.nunix) hosts;
      user = config.nunix.self.user;
      address = hosts.${litsearch.host}.tailscale.ipv4;
      documents = config.home-manager.users.${user}.xdg.userDirs.documents;
      vault = "${documents}/${litsearch.vaultName}";
      package =
        if cuda then
          cudaPkgs.litsearch-server
        else
          (pkgs.extend inputs.litsearch.overlays.default).litsearch-server;
      clientAddresses = concatMap (
        name: with hosts.${name}.tailscale; [
          ipv4
          ipv6
        ]
      ) litsearch.clients;
      nvidiaNodes = [
        "/dev/nvidiactl"
        "/dev/nvidia0"
        "/dev/nvidia-modeset"
        "/dev/nvidia-uvm"
        "/dev/nvidia-uvm-tools"
      ];
    in
    {
      # The CUDA package set and cache come from the cuda aspect. Imports cannot
      # read config, so this reads the constant above.
      imports = optional cuda nixos.cuda;

      # Clients find the server through nunix.hosts.<host>, so the importing
      # host must be that one.
      assertions = singleton {
        assertion = litsearch.host == config.networking.hostName;
        message = "litsearch.host must be ${config.networking.hostName}, which runs the litsearch server.";
      };

      # The vault is synced by Syncthing; the server writes its Markdown cache
      # inside it.
      systemd.tmpfiles.settings.litsearch =
        genAttrs [ "${vault}/.litsearch" "${vault}/.litsearch/md" ]
          (_: {
            d = {
              inherit user;
              group = config.users.users.${user}.group;
              mode = "0755";
            };
          });

      systemd = {
        # One CPU and memory budget, below interactive work.
        slices.litsearch = {
          description = "litsearch server";
          sliceConfig = {
            CPUWeight = 50;
            CPUQuota = if cuda then "200%" else "800%";
            MemoryHigh = if cuda then "6G" else "10G";
          };
        };

        services.litsearch = {
          description = "litsearch literature search server";
          after = [
            "network-online.target"
            "tailscaled.service"
          ];
          wants = [
            "network-online.target"
            "tailscaled.service"
          ];
          wantedBy = singleton "multi-user.target";

          environment = {
            HOME = "%S/litsearch";
            # Models download here on first start.
            FASTEMBED_CACHE_DIR = "%S/litsearch/models";
          }
          // optionalAttrs cuda {
            # libcuda comes from the NVIDIA driver, not from the closure.
            LD_LIBRARY_PATH = "/run/opengl-driver/lib";
          };

          serviceConfig = {
            ExecStart = "${getExe package} serve --bind ${address}:${toString litsearch.port} --vault ${vault} --state-dir %S/litsearch --device ${litsearch.device}";
            User = user;
            Group = config.users.users.${user}.group;
            Slice = config.systemd.slices.litsearch.name;
            StateDirectory = "litsearch";
            # The tailnet address may appear only after tailscaled settles.
            Restart = "on-failure";
            RestartSec = 10;

            # HARDENING
            CapabilityBoundingSet = "";
            LockPersonality = true;
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHome = "read-only";
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectSystem = "strict";
            ReadWritePaths = [ "${vault}/.litsearch" ];
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
            UMask = "0077";

            # The tailnet reaches devices outside this flake, so only the client
            # hosts get in. Internet egress stays open for the model download.
            IPAddressDeny = [
              "100.64.0.0/10"
              "fd7a:115c:a1e0::/48"
            ];
            IPAddressAllow = clientAddresses;
          }
          // (
            if cuda then
              {
                PrivateDevices = false;
                DevicePolicy = "closed";
                DeviceAllow = map (node: "${node} rw") nvidiaNodes;
              }
            else
              { PrivateDevices = true; }
          );
        };
      };
    };

  config.flake.modules.homeManager.litsearch =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      system = pkgs.stdenv.hostPlatform.system;
      toml = pkgs.formats.toml { };
      address = osConfig.nunix.hosts.${litsearch.host}.tailscale.ipv4;
    in
    {
      home.packages = singleton inputs.litsearch.packages.${system}.client;

      xdg.configFile."lit/config.toml".source = toml.generate "lit-config.toml" {
        server = "http://${address}:${toString litsearch.port}";
        vault = "${config.xdg.userDirs.documents}/${litsearch.vaultName}";
      };

      nunix.agentSkills.sources.litsearch = inputs.litsearch.packages.${system}.skill;
    };
}
