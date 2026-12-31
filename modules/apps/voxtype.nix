# VoxType speech-to-text: the Home Manager client on every desktop, and the
# whisper-server aspect for the workstation that serves the fleet. The server
# host is the single registered workstation, or none.
{
  inputs,
  config,
  lib,
  ...
}:
let
  workstations = lib.attrNames config.nunix.workstations;
in
{
  flake.modules.nixos.voxtype-server =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkIf;
      inherit (lib.strings) escapeShellArgs;
      server = config.nunix.voxtype.server;
      serverIp = config.nunix.hosts.${server.host}.tailscale.ipv4;
      modelDefinitions = import "${inputs.voxtype}/nix/models.nix";
    in
    {
      assertions = singleton {
        assertion = server.host != null && config.networking.hostName == server.host;
        message = "VoxType server aspect must be imported on nunix.voxtype.server.host (${toString server.host}).";
      };

      # Bind only to the server's Tailscale address, never LAN or public interfaces.
      systemd.services.whisper-server = mkIf (server.host != null) {
        description = "GPU transcription for VoxType clients over Tailscale";
        wantedBy = singleton "multi-user.target";
        wants = singleton "tailscaled.service";
        after = singleton "tailscaled.service";
        serviceConfig = {
          ExecStart = escapeShellArgs [
            (getExe' (pkgs.whisper-cpp.override { vulkanSupport = true; }) "whisper-server")
            "--model"
            (pkgs.fetchurl { inherit (modelDefinitions.large-v3-turbo) url hash; })
            "--host"
            serverIp
            "--port"
            (toString server.port)
            "--language"
            "auto"
            # VoxType's remote mode posts to the OpenAI-compatible path.
            "--inference-path"
            "/v1/audio/transcriptions"
          ];
          Restart = "on-failure";
          RestartSec = 5;
          DynamicUser = true;
          SupplementaryGroups = [
            "render"
            "video"
          ];
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectHome = true;
          ProtectSystem = "strict";
          IPAddressDeny = "any";
          IPAddressAllow = map (host: "${config.nunix.hosts.${host}.tailscale.ipv4}/32") server.clients;
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
          UMask = "0077";
        };
      };
    };

  flake.modules.nixos.voxtype =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) recursiveUpdate;
      inherit (lib.lists) head length singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.modules) mkForce mkIf;
      inherit (lib.options) mkOption;
      inherit (lib.strings) concatStringsSep;
      inherit (lib.trivial) importTOML;
      inherit (lib.types)
        listOf
        nullOr
        port
        str
        ;

      cfg = config.nunix.voxtype;
      # Without a whisper-server host every client transcribes locally.
      remote = cfg.server.host != null;
      osConfig = config;
      serverIp = config.nunix.hosts.${cfg.server.host}.tailscale.ipv4;
      endpoint = "http://${serverIp}:${toString cfg.server.port}";

      settings = {
        state_file = "auto";

        # DMS owns the waveform OSD.
        osd.enabled = false;

        hotkey.enabled = false;

        audio = {
          device = "default";
          max_duration_secs = 60;
          sample_rate = 16000;
          feedback.enabled = true;
        };
        whisper = {
          language = [
            "en"
            "pl"
          ];
          translate = false;
        };
        output = {
          fallback_to_clipboard = true;
          # Paste the transcription as Unicode text without mapping letters to keypresses.
          mode = "paste";
          notification = {
            on_recording_start = false;
            on_recording_stop = false;
            on_transcription = false;
            on_no_speech = true;
          };
        };
      };

      # Remote mode sends only the first language of a list, so let the server detect it.
      remoteConfig = (pkgs.formats.toml { }).generate "voxtype-remote.toml" (
        recursiveUpdate (importTOML "${inputs.voxtype}/config/default.toml") (
          recursiveUpdate settings {
            whisper = {
              mode = "remote";
              remote_endpoint = endpoint;
              language = "auto";
            };
            # whisper-server ends every segment with a newline, which voxtype would type as Enter.
            output.post_process.command = "${getExe' pkgs.coreutils "tr"} -d '\\n'";
          }
        )
      );

      client =
        { config, ... }:
        let
          voxtype = config.programs.voxtype;
        in
        {
          imports = singleton inputs.voxtype.homeManagerModules.default;

          home.packages = with pkgs; [
            wl-clipboard
            wtype
          ];

          programs.voxtype = {
            enable = true;
            engine = "whisper";
            package = if osConfig.hardware.graphics.enable then pkgs.voxtype-vulkan else pkgs.voxtype;
            model.name = if osConfig.hardware.nvidia.enabled then "large-v3-turbo" else "medium";
            service.enable = true;
            settings = recursiveUpdate settings {
              # As a fallback, load the model when recording starts and free it afterwards.
              whisper.on_demand_loading = remote;
            };
          };

          # The probe picks which daemon runs: the remote one while the server is healthy, the local one otherwise.
          systemd.user = mkIf remote {
            services = {
              voxtype = {
                Unit = {
                  Conflicts = singleton "voxtype-remote.service";
                  # Restart the daemon when its generated configuration changes.
                  X-Restart-Triggers = singleton "${config.xdg.configFile."voxtype/config.toml".source}";
                };
                Install.WantedBy = mkForce [ ];
              };

              voxtype-remote = {
                Unit = {
                  Description = "VoxType daemon transcribing on ${cfg.server.host}";
                  PartOf = singleton "graphical-session.target";
                  After = [
                    "graphical-session.target"
                    "pipewire.service"
                    "pipewire-pulse.service"
                    # The ordering works in both directions: systemd stops the conflicting
                    # daemon, releasing its lock, before starting the other one.
                    "voxtype.service"
                  ];
                  Conflicts = singleton "voxtype.service";
                  X-Restart-Triggers = singleton "${remoteConfig}";
                };
                Service = {
                  ExecStart = "${getExe' voxtype.package "voxtype"} --config ${remoteConfig} daemon";
                  Restart = "on-failure";
                  RestartSec = 5;
                };
              };

              voxtype-probe = {
                Unit = {
                  Description = "Select the VoxType daemon by whisper-server reachability";
                  OnSuccess = singleton "voxtype-remote.service";
                  OnFailure = singleton "voxtype.service";
                };
                Service = {
                  Type = "oneshot";
                  ExecStart = "${getExe pkgs.curl} --fail --silent --show-error --noproxy '*' --max-time 3 ${endpoint}/health";
                };
              };
            };

            timers.voxtype-probe = {
              Unit.Description = "Probe whisper-server for VoxType";
              Timer = {
                OnActiveSec = 0;
                OnUnitActiveSec = "30s";
              };
              Install.WantedBy = singleton "graphical-session.target";
            };
          };
        };
    in
    {
      options.nunix.voxtype.server = {
        host = mkOption {
          type = nullOr str;
          default = null;
          description = ''
            Host running the whisper-server that VoxType clients prefer. Null means
            there is none and clients transcribe locally.
          '';
        };
        port = mkOption {
          type = port;
          default = 18080;
          description = "Port of the whisper-server on the host's Tailscale address.";
        };
        clients = mkOption {
          type = listOf str;
          default = [
            "horus"
            "isis"
            "lindbladian"
          ];
          description = "Hosts allowed to reach the whisper-server, including the server itself.";
        };
      };

      config = {
        nunix.voxtype.server.host = if workstations == [ ] then null else head workstations;

        home-manager.sharedModules = singleton client;

        assertions = [
          {
            assertion = length workstations <= 1;
            message = "VoxType expects at most one workstation to run the whisper-server, found: ${concatStringsSep ", " workstations}.";
          }
        ];
      };
    };
}
