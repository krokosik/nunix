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

      gsrKmsServer = getExe' pkgs.gpu-screen-recorder "gsr-kms-server";
    in
    {
      imports = [
        inputs.dms.nixosModules.dank-material-shell
        inputs.dms-plugin-registry.nixosModules.default
      ];

      programs.dank-material-shell = {
        enable = true;
        enableAudioWavelength = true;
        enableCalendarEvents = false;
        enableSystemMonitoring = true;
        enableVPN = true;

        systemd = {
          enable = true;
          restartIfChanged = true;
        };

        plugins = {
          quickCapture.enable = true;
          voxTypeOsd.enable = true;
          calculator.enable = true;
          emojiLauncher.enable = true;
          aiOverviewControl.enable = true;
          dankKDEConnect.enable = true;
        };

      };

      # Allow the primary local user to start the recorder's KMS capture helper.
      security.polkit.extraConfig = /* javascript */ ''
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

      # PLUGIN DEPS
      environment.systemPackages = with pkgs; [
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
