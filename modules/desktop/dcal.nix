# Dux Calendar (dcal). `nixos.dcal` installs the app and starts its daemon with
# the graphical session on every desktop. `homeManager.dcal-export` is off by
# default and periodically writes upcoming events to a JSON file. A host enables
# it by importing the module and setting `services.dcal-export`
# (see hosts/lindbladian).
_: {
  flake.modules.nixos.dcal = {
    programs.dux-calendar = {
      enable = true;
      systemd.enable = true;
    };
  };

  flake.modules.homeManager.dcal-export =
    {
      config,
      lib,
      pkgs,
      osConfig ? { },
      ...
    }:
    let
      inherit (lib)
        mkOption
        mkEnableOption
        mkIf
        types
        ;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;

      cfg = config.services.dcal-export;
      osDcal = osConfig.programs.dux-calendar or { };
      daemonUnit = "dcal.service";

      # Field names come from dux-calendar core/internal/ipc/handlers.go:
      # events.list -> {events: [{uid, summary, location, start, end, allDay,
      # status, calendarId, ...}], total}; calendars.list -> [{id, name, hidden, ...}].
      # events.list returns events from hidden calendars too, so the script
      # drops them using the `hidden` flag from calendars.list.
      # The jq mappings fall back to alternative fields in case one is renamed upstream.
      # Retries and ordering are handled by the systemd units, not by this script.
      exportScript = pkgs.writeShellApplication {
        name = "dcal-export";
        runtimeInputs = [
          cfg.package
          pkgs.coreutils
          pkgs.jq
        ];
        text = /* bash */ ''
          out=${lib.escapeShellArg cfg.outputFile}
          outdir=$(dirname "$out")
          mkdir -p "$outdir"

          start=${lib.escapeShellArg cfg.startOfRange}
          from=$(date --date "$start" --iso-8601=seconds)
          to=$(date --date "$start + ${toString cfg.days} days" --iso-8601=seconds)

          tmp=$(mktemp "$outdir/.$(basename "$out").XXXXXX")
          trap 'rm -f "$tmp" "$tmp.events" "$tmp.cals"' EXIT

          dcal ipc events.list "from=$from" "to=$to" > "$tmp.events"
          dcal ipc calendars.list > "$tmp.cals"

          jq --null-input \
            --arg generated "$(date --iso-8601=seconds)" \
            --argjson includeCancelled ${lib.boolToString cfg.includeCancelled} \
            --argjson includeHidden ${lib.boolToString cfg.includeHidden} \
            --argjson only ${lib.escapeShellArg (builtins.toJSON cfg.calendars)} \
            --slurpfile ev "$tmp.events" \
            --slurpfile cal "$tmp.cals" '
              (($cal[0] // []) | map({ key: (.id | tostring), value: (.name // .providerName // (.id | tostring)) }) | from_entries) as $names
              | (($cal[0] // []) | map(select(.hidden // false) | (.id | tostring))) as $hidden
              | {
                  generated: $generated,
                  events: (
                    ($ev[0].events // [])
                    | map(select($includeCancelled or (.status // "") != "cancelled"))
                    | map(select($includeHidden or ((.calendarId | tostring) as $id | $hidden | index($id) == null)))
                    | map({
                        uid: (.uid // (.id | tostring)),
                        title: (.summary // .title // ""),
                        start: .start,
                        end: .end,
                        allDay: (.allDay // false),
                        calendar: ($names[(.calendarId | tostring)] // (.calendarId | tostring) // ""),
                        location: (.location // "")
                      })
                    | map(select(($only | length) == 0 or (.calendar as $c | $only | index($c) != null)))
                    # The same event can be subscribed in several accounts. Recurring
                    # instances share a uid but differ in start, so they are kept.
                    | unique_by([.uid, .start])
                    | sort_by(.start)
                  )
                }' > "$tmp"

          # Keep the previous file if the output is not valid.
          jq --exit-status '.events | type == "array"' "$tmp" > /dev/null
          chmod 0644 "$tmp"
          mv "$tmp" "$out"
        '';
      };
    in
    {
      options.services.dcal-export = {
        enable = mkEnableOption "periodic export of Dux Calendar events to a JSON file";

        package = mkOption {
          type = types.package;
          default = osDcal.package or pkgs.dux-calendar;
          defaultText = lib.literalExpression "osConfig.programs.dux-calendar.package or pkgs.dux-calendar";
          description = "The dux-calendar package providing the `dcal` CLI.";
        };

        outputFile = mkOption {
          type = types.path;
          example = "/home/alice/export/events.json";
          description = ''
            File to write. Its directory is created when missing. The file is
            replaced atomically, so readers never see a partial write.
          '';
        };

        days = mkOption {
          type = types.ints.positive;
          default = 8;
          description = "Length of the exported range in days, counted from `startOfRange`.";
        };

        startOfRange = mkOption {
          type = types.str;
          default = "today 00:00";
          example = "monday 00:00";
          description = "Start of the exported range, any expression accepted by `date --date`.";
        };

        includeCancelled = mkOption {
          type = types.bool;
          default = false;
          description = "Whether to keep events whose status is `cancelled`.";
        };

        calendars = mkOption {
          type = types.listOf types.str;
          default = [ ];
          example = [ "Work" ];
          description = "Names of the calendars to export. Empty means all calendars, minus hidden ones unless `includeHidden` is set.";
        };

        includeHidden = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Also export calendars that are hidden in dcal. When false, hidden
            calendars stay out even if they are listed in `calendars`.
          '';
        };

        onCalendar = mkOption {
          type = types.str;
          default = "*:0/15";
          description = "systemd calendar expression for the periodic export. The default is every 15 minutes.";
        };

        requireDaemonUnit = mkOption {
          type = types.bool;
          default = osDcal.systemd.enable or false;
          defaultText = lib.literalExpression "osConfig.programs.dux-calendar.systemd.enable or false";
          description = ''
            Tie the export to the `${daemonUnit}` user unit: run after it, skip
            runs while it is inactive, and start and stop the timer together
            with it. Disable this when dcal is started some other way; the
            timer then runs from `timers.target`.
          '';
        };
      };

      config = mkIf cfg.enable {
        systemd.user = {
          services.dcal-export = {
            Unit = {
              Description = "Export Dux Calendar events to ${cfg.outputFile}";
              # Allow up to 6 retries in a minute while the daemon is still starting and IPC is not ready.
              StartLimitIntervalSec = 60;
              StartLimitBurst = 6;
            }
            // lib.optionalAttrs cfg.requireDaemonUnit {
              After = singleton daemonUnit;
              # Requisite, not Requires: fail if the daemon is inactive instead of starting it.
              Requisite = singleton daemonUnit;
            };
            Service = {
              Type = "oneshot";
              ExecStart = getExe exportScript;
              Restart = "on-failure";
              RestartSec = 5;
            };
          };

          timers.dcal-export = {
            Unit = {
              Description = "Export Dux Calendar events periodically";
            }
            # PartOf makes stopping or restarting the daemon also stop or restart the timer.
            // lib.optionalAttrs cfg.requireDaemonUnit { PartOf = singleton daemonUnit; };
            Timer = {
              OnCalendar = cfg.onCalendar;
              # Run once 30 s after the timer starts (at login), then on the schedule.
              OnActiveSec = "30s";
              Persistent = true;
            };
            Install.WantedBy = singleton (if cfg.requireDaemonUnit then daemonUnit else "timers.target");
          };
        };
      };
    };
}
