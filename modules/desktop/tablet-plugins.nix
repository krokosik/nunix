{
  flake.modules.nixos.tablet-mode =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.modules) mkOrder;
      inherit (lib.strings) makeBinPath;

      # Match Hyprgrass's patched wf-touch API.
      wfTouch = pkgs.wf-touch.overrideAttrs (old: {
        version = "0-unstable-2021-03-19";
        src = pkgs.fetchFromGitHub {
          owner = "WayfireWM";
          repo = "wf-touch";
          rev = "8974eb0f6a65464b63dd03b842795cb441fb6403";
          hash = "sha256-MjsYeKWL16vMKETtKM5xWXszlYUOEk3ghwYI85Lv4SE=";
        };
        mesonFlags = (old.mesonFlags or [ ]) ++ [ "-Dtests=disabled" ];
      });

      hyprgrass =
        ((pkgs.hyprlandPlugins.override { hyprland = config.programs.hyprland.package; }).hyprgrass.override
          {
            wf-touch = wfTouch;
          }
        ).overrideAttrs
          (old: {
            # Use Hyprgrass's upstream compatibility pin for Hyprland 0.57.2.
            version = "0.8.2-unstable-2026-11-08";
            src = pkgs.fetchFromGitHub {
              owner = "horriblename";
              repo = "hyprgrass";
              rev = "50e166017adc294c0c780c123022deebe99a4b05";
              hash = "sha256-RcoDB1XNsGengdoZ3KCsbVGzex6oE7t9ZKkSao/1ctU=";
            };
            buildInputs = old.buildInputs ++ [ pkgs.lua5_5 ];

            # A border hold should not resize the gaps between tiled windows in the scrolling layout.
            postPatch = (old.postPatch or "") + /* bash */ ''
              substituteInPlace src/GestureManager.cpp \
                --replace-fail 'if (w && !Fullscreen::controller()->isFullscreen(w)) {' \
                  'if (w && w->isFloating() && !Fullscreen::controller()->isFullscreen(w)) {'
            '';
          });
    in
    {
      programs.iio-hyprland = {
        enable = true;
        package = pkgs.iio-hyprland.overrideAttrs {
          version = "${pkgs.iio-hyprland.version}-lua";
          src = pkgs.fetchFromGitHub {
            owner = "ThorTuwy";
            repo = "lua-iio-hyprland";
            rev = "c5f55e49d0bc54d51c8f9c34e0e8fb2f640bd4b3";
            hash = "sha256-/daGR3X0l6TniCNRzXCSyX2N5mqVLN0n8LWe0Ki2U3w=";
          };
        };
      };

      home-manager.users.${config.nunix.self.user} =
        { config, osConfig, ... }:
        {
          wayland.windowManager.hyprland = {
            plugins = singleton hyprgrass;

            # Load after DMS's dynamic Lua so laptop-mode values can be restored.
            extraConfig = mkOrder 1501 /* lua */ ''
              dofile("${./_tablet-mode/gestures.lua}")
            '';
          };

          # The tablet watcher owns activation; no login enablement or layout changes.
          systemd.user.services.surface-tablet-rotation = {
            Unit = {
              Description = "Surface tablet display and input rotation";
              PartOf = [
                config.wayland.systemd.target
                "surface-tablet-mode.service"
              ];
              ConditionPathExists = "%t/surface-tablet/tablet";
            };
            Service = {
              ExecStart = "${getExe osConfig.programs.iio-hyprland.package} eDP-1";
              Environment = singleton "PATH=${
                makeBinPath (
                  with pkgs;
                  [
                    hyprland
                    jq
                  ]
                )
              }";
              ExecStopPost = "${getExe' pkgs.hyprland "hyprctl"} eval 'hl.monitor({output = \"eDP-1\", transform = 0}); hl.config({input = {touchdevice = {transform = 0}, tablet = {transform = 0}}})'";
              Restart = "always";
              RestartSec = 2;
              NoNewPrivileges = true;
            };
          };
        };
    };
}
