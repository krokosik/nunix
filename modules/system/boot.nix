{
  flake.modules.nixos.boot = {
    # SYSTEMD-BOOT CONFIGURATION
    boot = {
      consoleLogLevel = 0;
      kernelParams = [
        "quiet"
        "udev.log_level=3"
      ];
      loader = {
        systemd-boot = {
          enable = true;
          configurationLimit = 10;
        };
        efi = {
          efiSysMountPoint = "/boot";
          canTouchEfiVariables = true;
        };
      };
    };
  };
}
