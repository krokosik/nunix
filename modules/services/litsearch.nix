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

  # Watches the vault and converts new or changed PDFs. BibLib and Syncthing
  # write PDFs flat into SYSTEM/BIBLIB through a temp file and a rename, which
  # a path unit sees as a directory entry change (the unit is not recursive, so
  # this relies on the flat layout). A paper's note in ZETA/PAPERS can change
  # its attachment link.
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

            # No debounce sleep. A PDF changed in the last 30 s is deferred, and
            # --follow waits for it to settle and re-scans when the vault changed
            # during the run (see the path unit). The JSON summary and progress
            # lines go to the journal.
            ExecStart = "${lit} --vault ${vault} convert --ocr auto --settle-secs 30 --follow";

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
        # directory. bibliography.json and refs.bib live in SYSTEM/BIBLIB too, so
        # every BibLib export triggers a run, which finds nothing to do. A trigger
        # while the service is active starts nothing: the path unit asks for a
        # start and systemd merges that into the running job, and nothing queues a
        # second one. `lit convert --follow` covers it by re-scanning until nothing
        # changed during a pass, so no change is left unconverted.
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
