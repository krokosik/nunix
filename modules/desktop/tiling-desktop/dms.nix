{ inputs, ... }:
{
  flake.modules.nixos.tiling-desktop =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkDefault;

      gsrKmsServer = getExe' pkgs.gpu-screen-recorder "gsr-kms-server";
      pluginPackages = inputs.dms-plugin-registry.packages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      programs.dux-shell = {
        enable = true;

        systemd = {
          enable = true;
          restartIfChanged = true;
        };

        plugins = {
          quickCapture.src = pluginPackages.quickCapture;
          voxTypeOsd.src = pluginPackages.voxTypeOsd;
          calculator.src = pluginPackages.calculator;
          emojiLauncher.src = pluginPackages.emojiLauncher;
          aiOverviewControl.src = pluginPackages.aiOverviewControl;
          dankKDEConnect.src = pluginPackages.dankKDEConnect;
          dankPomodoroTimer.src = pluginPackages.dankPomodoroTimer;
        };

      };

      services = {
        power-profiles-daemon.enable = mkDefault true;
        geoclue2.enable = mkDefault true;
      };

      # Allow the primary local user to start the recorder's KMS capture helper.
      security.polkit = {
        enable = mkDefault true;
        enablePkexecWrapper = true; # Needed for gpu screen recording
        extraConfig = /* javascript */ ''
          polkit.addRule(function(action, subject) {
            if (action.id === "org.freedesktop.policykit.exec" &&
                action.lookup("user") === "root" &&
                (action.lookup("program") === "${gsrKmsServer}" ||
                 action.lookup("program") === "/run/current-system/sw/bin/gsr-kms-server") &&
                subject.user === "${config.nunix.self.user}" &&
                subject.local && subject.active) {
              return polkit.Result.YES;
            }
          });
        '';
      };

      # PLUGIN DEPS
      environment.systemPackages = with pkgs; [
        # VPN CONTROLS
        glib
        networkmanager

        # QUICK CAPTURE
        ffmpeg
        gpu-screen-recorder
        imagemagick
        img2pdf
        tesseract
        zbar
      ];
    };
}
