{ inputs, ... }:
{
  flake.modules.nixos.surface =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = singleton inputs.nixos-hardware.nixosModules.microsoft-surface-pro-intel;

      # INPUT
      services.iptsd = {
        enable = true;
        config.Touchscreen = {
          DisableOnPalm = true;
          DisableOnStylus = true;
        };
      };

      environment.etc."iptsd.d/91-calibration-045E-0C37.conf".source =
        ./_iptsd/91-calibration-045E-0C37.conf;

      systemd.services."iptsd@".restartTriggers = singleton (
        config.environment.etc."iptsd.d/91-calibration-045E-0C37.conf".source
      );

      # The Type Cover and a USB keyboard must work at the LUKS prompt.
      boot = {
        initrd.availableKernelModules = [
          "pinctrl_tigerlake"
          "intel_lpss_pci"
          "8250_dw"
          "surface_aggregator"
          "surface_aggregator_registry"
          "surface_aggregator_hub"
          "surface_hid_core"
          "surface_hid"
          "hid_multitouch"
          "usbhid"
          "xhci_pci"
        ];

        # The default also includes --firmware-builtin
        loader.limine.secureBoot.autoEnrollKeys.extraArgs = singleton "--microsoft";

        # Capture firmware-enforced CPU limits during the first minute after boot.
        kernelModules = singleton "msr";

        # Avoid a 5 second stall on each resume after a UEFI variable write.
        kernelPatches = singleton {
          name = "spi-nor-no-status-read-on-resume";
          patch = ./_patches/spi-nor-no-status-read-on-resume.patch;
        };
      };

      # FIRMWARE AND TOOLS
      hardware = {
        cpu.intel.updateMicrocode = true;
        microsoft-surface.kernelVersion = "stable";

        enableRedistributableFirmware = true;

        # iio-hyprland consumes accelerometer orientation from iio-sensor-proxy.
        sensor.iio.enable = true;
      };

      # iptsd exposes virtual input devices. Applications need libwacom's Surface
      # bus support as well as its tablet definitions.
      nixpkgs.overlays = singleton (
        _final: prev: {
          libwacom = prev.callPackage "${inputs.nixpkgs}/pkgs/by-name/li/libwacom-surface/package.nix" {
            libwacom = prev.libwacom;
          };
        }
      );

      environment.systemPackages = with pkgs; [
        surface-control
        iptsd
        v4l-utils
      ];
    };
}
