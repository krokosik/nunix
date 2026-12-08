# Literature search converter. Only the library host converts papers: the vault
# syncs between desktops through Syncthing, so a second converter would write
# the same Markdown and cause sync conflicts. Every other desktop runs the
# read-only client build (see apps/ai/litsearch.nix).
{ config, inputs, ... }:
let
  # The one host that runs `lit convert` and carries the full (OCR) package.
  libraryHost = "lindbladian";
in
{
  # Read by the Home Manager aspect to pick the package for each host.
  config.flake.nunix.litsearch = { inherit libraryHost; };

  # Watches the vault and converts new or changed PDFs. A systemd path unit is
  # not recursive: it sees new entries in SYSTEM/BIBLIB (a new paper's folder)
  # and in ZETA/PAPERS (its note), but not a PDF written later inside an
  # existing folder, nor one replaced in place. The timer covers those.
  config.flake.modules.nixos.litsearch-convert =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe getExe';
      inherit (config.nunix.self) user;
      inherit (config.users.users.${user}) group home;
      system = pkgs.stdenv.hostPlatform.system;
      lit = getExe inputs.litsearch.packages.${system}.default;
      vault = "${config.home-manager.users.${user}.xdg.userDirs.documents}/vault";
      md = "${vault}/.litsearch";
      # Model cache of OCR (pdf-inspector) and the convert lock of `lit`. Shared
      # with manual `lit convert` runs, so the lock covers both and the models
      # download once. Everything else under ~ is read-only for the service.
      cacheDirs = [
        "${home}/.cache/lit"
        "${home}/.cache/pdf-inspector"
      ];
    in
    {
      assertions = singleton {
        assertion = libraryHost == config.networking.hostName;
        message = "litsearch libraryHost must be ${config.networking.hostName}, which converts the vault.";
      };

      systemd = {
        services.litsearch-convert = {
          description = "Convert vault PDFs to Markdown (litsearch)";

          serviceConfig = {
            Type = "oneshot";
            User = user;
            Group = group;
            Nice = 15;
            IOSchedulingClass = "idle";
            MemoryHigh = "3G";
            CPUQuota = "200%";

            # Debounce: a paper adds a note, a folder and then its PDF within
            # seconds, and further triggers during this wait are absorbed. What is
            # still being written after it is deferred by `--settle-secs`.
            ExecStartPre = "${getExe' pkgs.coreutils "sleep"} 45";
            # The JSON summary and progress lines go to the journal.
            ExecStart = "${lit} --vault ${vault} convert --ocr auto --settle-secs 30";

            # HARDENING
            # The first OCR run downloads models, so the network stays open. No
            # MemoryDenyWriteExecute: not verified against ONNX Runtime.
            CapabilityBoundingSet = "";
            LockPersonality = true;
            NoNewPrivileges = true;
            PrivateDevices = true;
            PrivateTmp = true;
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHome = "read-only";
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectSystem = "strict";
            ReadWritePaths = [ md ] ++ cacheDirs;
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
            UMask = "0077";
          };
        };

        # Fires when an entry appears, disappears or is renamed in either
        # directory. A trigger while the service runs starts nothing new (the
        # service is already active) and is not queued; the timer catches up.
        paths.litsearch-convert = {
          description = "Convert PDFs when the vault's papers change";
          wantedBy = singleton "paths.target";
          pathConfig = {
            PathChanged = [
              "${vault}/SYSTEM/BIBLIB"
              "${vault}/ZETA/PAPERS"
            ];
            # A failed path unit stops watching, so keep the limit well above a
            # bulk Syncthing import.
            TriggerLimitIntervalSec = "10s";
            TriggerLimitBurst = 100;
          };
        };

        # Catches PDFs replaced in place or added inside an existing folder,
        # papers deferred while being written, and triggers lost during a run.
        timers.litsearch-convert = {
          description = "Hourly vault conversion sweep";
          wantedBy = singleton "timers.target";
          timerConfig = {
            OnCalendar = "hourly";
            Persistent = true;
            RandomizedDelaySec = "10min";
          };
        };

        tmpfiles.settings."10-litsearch-convert" =
          lib.genAttrs
            (
              [
                md
                "${md}/md"
              ]
              ++ cacheDirs
            )
            (_: {
              d = {
                inherit user group;
                mode = "0755";
              };
            });
      };
    };
}
