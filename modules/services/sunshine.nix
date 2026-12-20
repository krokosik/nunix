# One Sunshine instance, two capture targets.
#
# Sunshine connects to $XDG_RUNTIME_DIR/sunshine-wayland on every stream. On
# the desktop that symlink points at Hyprland. Game apps start cage-tty1, which
# ends the Hyprland session (and with it DMS and voxtype), stops whisper-server
# and runs a headless cage that retargets the symlink. Games then join cage as
# plain Wayland clients; X11 clients such as Steam use cage's XWayland, whose
# DISPLAY cage publishes in $XDG_RUNTIME_DIR. With programs.steam enabled, Big
# Picture is offered directly and nested in gamescope. Stopping cage, for whatever reason, restores greetd
# with a one-shot autologin, so a locked Hyprland is back for the next launch.
{
  flake.modules.nixos.sunshine =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) optional optionals singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.modules) mkBefore mkForce;
      inherit (lib.strings) escapeShellArg;

      user = config.nunix.self.user;
      home = config.users.users.${user}.home;

      waylandLink = "sunshine-wayland";
      x11DisplayFile = "sunshine-x11-display";
      desktopOutput = "DP-1";
      gameOutput = "HEADLESS-1";
      greetdRunfile = "/var/lib/greetd/runfile";

      coreutils = "${pkgs.coreutils}/bin";
      systemctl = getExe' config.systemd.package "systemctl";
      wlr-randr = getExe pkgs.wlr-randr;
      jq = getExe pkgs.jq;

      linkWaylandDisplay = pkgs.writeShellScript "sunshine-link-wayland" /* bash */ ''
        set -eu
        ${coreutils}/ln -sfn -- "''${WAYLAND_DISPLAY:?}" "''${XDG_RUNTIME_DIR:?}/${waylandLink}"
      '';

      # cage gives its XWayland DISPLAY only to this placeholder. Apps launched by Sunshine read it here.
      cageHost = pkgs.writeShellScript "sunshine-cage-host" /* bash */ ''
        set -eu
        ${linkWaylandDisplay}
        if [[ -n ''${DISPLAY-} ]]; then
          printf '%s\n' "$DISPLAY" > "$XDG_RUNTIME_DIR/${x11DisplayFile}.tmp"
          ${coreutils}/mv --force -- "$XDG_RUNTIME_DIR/${x11DisplayFile}.tmp" "$XDG_RUNTIME_DIR/${x11DisplayFile}"
        fi
        exec ${coreutils}/sleep infinity
      '';

      blankConsole = pkgs.writeShellScript "sunshine-blank-console" /* bash */ ''
        ${getExe' pkgs.util-linux "setterm"} --term linux --blank force > /dev/tty1 || true
      '';

      restoreDesktop = pkgs.writeShellScript "sunshine-restore-desktop" /* bash */ ''
        set -u
        if [[ $(${systemctl} is-system-running || true) == stopping ]]; then
          exit 0
        fi
        # greetd runs initial_session only while its runfile is missing.
        ${coreutils}/rm -f -- ${greetdRunfile}
        ${systemctl} start --no-block greetd.service whisper-server.service
      '';

      # Runs from Sunshine prep-cmds, so WAYLAND_DISPLAY is the symlink.
      sunshineMode = pkgs.writeShellScript "sunshine-mode" /* bash */ ''
        set -eu

        wait_for_output() {
          local output=$1 tries=$2
          while (( tries-- > 0 )); do
            if ${wlr-randr} --json 2>/dev/null \
              | ${jq} --exit-status --arg o "$output" 'any(.[]; .name == $o)' >/dev/null; then
              return 0
            fi
            ${coreutils}/sleep 0.5
          done
          printf 'Timed out waiting for Wayland output %s\n' "$output" >&2
          return 1
        }

        case "$1" in
          game)
            trap '${systemctl} stop cage-tty1.service || true' ERR
            ${systemctl} start cage-tty1.service
            wait_for_output ${gameOutput} 60
            ${wlr-randr} --output ${gameOutput} --custom-mode \
              "''${SUNSHINE_CLIENT_WIDTH:-1920}x''${SUNSHINE_CLIENT_HEIGHT:-1080}@''${SUNSHINE_CLIENT_FPS:-60}Hz"
            ;;
          desktop)
            if ${systemctl} is-active --quiet cage-tty1.service; then
              ${systemctl} stop cage-tty1.service
            fi
            wait_for_output ${desktopOutput} 180
            ;;
          *) exit 2 ;;
        esac
      '';

      hookshotDirectory = "${home}/media/games/Hookshot/bin";
      hookshot = escapeShellArg "${hookshotDirectory}/hookshot";
      launchHookshot = pkgs.writeShellScript "launch-hookshot" /* bash */ ''
        set -e
        cd -- ${escapeShellArg hookshotDirectory}
        exec ${hookshot}
      '';

      steam = getExe config.programs.steam.package;

      # Steam runs in its own session so Sunshine's SIGTERM reaches only this wrapper, which
      # asks Steam to quit cleanly (cloud saves sync) within the app's exit-timeout.
      launchSteam = pkgs.writeShellScript "launch-steam" /* bash */ ''
        set -u

        running() {
          ${getExe' pkgs.procps "pgrep"} --uid "$UID" --exact steam >/dev/null
        }

        shutdown_steam() {
          local tries=80
          running || return 0
          ${steam} -shutdown || true
          while running && (( tries-- > 0 )); do
            ${coreutils}/sleep 0.5
          done
        }

        # A desktop Steam left running would take over the launch.
        shutdown_steam

        display_file="$XDG_RUNTIME_DIR/${x11DisplayFile}"
        if [[ ! -s $display_file ]]; then
          printf 'cage has not published an XWayland display in %s\n' "$display_file" >&2
          exit 1
        fi
        DISPLAY=$(<"$display_file")
        export DISPLAY

        ${getExe' pkgs.util-linux "setsid"} --wait -- "$@" &
        child=$!
        trap shutdown_steam TERM
        while kill -0 "$child" 2>/dev/null; do
          wait "$child"
        done
      '';

      # Nested in cage, which stays the surface Sunshine captures.
      steamGamescope = pkgs.writeShellScript "steam-gamescope" /* bash */ ''
        exec ${getExe pkgs.gamescope} --backend wayland \
          --output-width "''${SUNSHINE_CLIENT_WIDTH:-1920}" \
          --output-height "''${SUNSHINE_CLIENT_HEIGHT:-1080}" \
          --nested-refresh "''${SUNSHINE_CLIENT_FPS:-60}" \
          --fullscreen --steam \
          -- ${steam} -gamepadui
      '';

      mkGameApp =
        {
          name,
          cmd,
          check ? null,
          exitTimeout ? 5,
        }:
        {
          inherit name cmd;
          auto-detach = false;
          exit-timeout = exitTimeout;
          prep-cmd =
            optional (check != null) { do = check; }
            ++ singleton {
              do = "${sunshineMode} game";
              undo = "${sunshineMode} desktop";
            };
        };
    in
    {
      services.sunshine = {
        enable = true;
        autoStart = true;
        capSysAdmin = false;
        openFirewall = true;

        settings = {
          capture = "wlr";
          encoder = "nvenc";
          # Hyprland's monitor. cage has only HEADLESS-1, which Sunshine falls back to.
          output_name = desktopOutput;
        };

        applications.apps = [
          {
            name = "Desktop";
            prep-cmd = singleton { do = "${sunshineMode} desktop"; };
          }
          (mkGameApp {
            name = "Hookshot";
            cmd = "${launchHookshot}";
            check = "${coreutils}/test -x ${hookshot}";
          })
        ]
        ++ optionals config.programs.steam.enable [
          (mkGameApp {
            name = "Steam Big Picture";
            cmd = "${launchSteam} ${steam} -gamepadui";
            exitTimeout = 45;
          })
          (mkGameApp {
            name = "Steam Big Picture (gamescope)";
            cmd = "${launchSteam} ${steamGamescope}";
            exitTimeout = 45;
          })
        ];
      };

      users.users.${user} = {
        extraGroups = singleton "uinput";
        # Sunshine must outlive the Hyprland session it tears down.
        linger = true;
      };

      systemd.user.services = {
        sunshine = {
          wantedBy = mkForce (singleton "default.target");
          partOf = mkForce [ ];
          # Not partOf the link: it is a oneshot, and restarting Sunshine would drop live streams.
          wants = mkForce (singleton "${waylandLink}-link.service");
          after = mkForce (singleton "${waylandLink}-link.service");
          environment = {
            LD_LIBRARY_PATH = "/run/opengl-driver/lib";
            WAYLAND_DISPLAY = waylandLink;
          };
        };

        sunshine-wayland-link = {
          description = "Point Sunshine at the Hyprland session";
          after = singleton "graphical-session.target";
          partOf = singleton "graphical-session.target";
          wantedBy = singleton "graphical-session.target";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = linkWaylandDisplay;
          };
        };
      };

      # Headless game compositor on its own logind seat session.
      services.cage = {
        enable = true;
        inherit user;
        program = cageHost;
        environment.WLR_BACKENDS = "headless,libinput";
      };

      systemd.services.cage-tty1 = {
        wantedBy = mkForce [ ];
        conflicts = [
          "greetd.service"
          "whisper-server.service"
        ];
        after = [
          "greetd.service"
          "whisper-server.service"
        ];
        serviceConfig = {
          ExecStartPre = "+${blankConsole}";
          # cage waits for its primary client on SIGTERM, so end the placeholder first.
          # pam_systemd moves cage out of this cgroup, so systemd cannot kill it itself.
          ExecStop = "${getExe' pkgs.procps "pkill"} --parent $MAINPID";
          ExecStopPost = "+${restoreDesktop}";
        };
      };

      # The cage module also starts cage-tty1 at boot. greetd must own tty1 instead.
      systemd.targets.graphical.wants = mkForce [ ];

      services.greetd.settings = {
        # The runfile is persistent, so boot keeps the password greeter. Removing it enables one autologin.
        general.runfile = greetdRunfile;
        initial_session = {
          inherit user;
          command = "${getExe config.programs.uwsm.package} start -e -D Hyprland hyprland.desktop";
        };
      };

      systemd.tmpfiles.settings.sunshine-greetd = {
        "/var/lib/greetd".d.mode = "0755";
        ${greetdRunfile}.f.mode = "0644";
      };

      # Run this exception before the general wheel authentication rule.
      security.polkit.extraConfig = mkBefore /* javascript */ ''
        polkit.addRule(function(action, subject) {
          if (subject.user == "${user}" &&
              action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("unit") == "cage-tty1.service" &&
              (action.lookup("verb") == "start" || action.lookup("verb") == "stop")) {
            return polkit.Result.YES;
          }
        });
      '';
    };
}
