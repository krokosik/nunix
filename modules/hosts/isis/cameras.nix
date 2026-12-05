{ ... }:
{
  flake.modules.nixos.isis =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.kernel) module;
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkAfter;

      cameraSource = pkgs.callPackage ./_cameras/source.nix { };
      tuning = pkgs.callPackage ./_cameras/tuning.nix {
        inherit cameraSource;
      };
      surfaceLibcamera = pkgs.libcamera.overrideAttrs (
        finalAttrs: old: {
          patches = (old.patches or [ ]) ++ [
            "${cameraSource}/patches/libcamera/softisp-agc-proportional.patch"
            "${cameraSource}/patches/libcamera/softisp-fix-black-level-order.patch"
            "${cameraSource}/patches/libcamera/softisp-split-awb-from-ccm.patch"
            "${cameraSource}/patches/libcamera/softisp-awb-use-libipa-bayes.patch"
            "${cameraSource}/patches/libcamera/softisp-stats-sums-to-8bit.patch"
            "${cameraSource}/patches/libcamera/softisp-agc-gain-floor.patch"
          ];
          postInstall = (old.postInstall or "") + /* bash */ ''
            install --mode=0644 ${tuning}/*.yaml "$out/share/libcamera/ipa/simple/"
          '';

          # patches need to be migrated to 0.8.0
          version = "0.7.2";

          src = pkgs.fetchFromGitLab {
            domain = "gitlab.freedesktop.org";
            owner = "camera";
            repo = "libcamera";
            tag = "v${finalAttrs.version}";
            hash = "sha256-vhFkeT1j2KKm+CVvGrtH5BEYJSEdaX7N7DRdA0a9EWk=";
          };
        }
      );
    in
    {
      # Keep mainline ISYS and libcamera's software ISP instead of Facter's HAL stack.
      hardware.facter.detected.camera.ipu6.enable = false;

      # Preserve the original calibration alongside the generated libcamera YAML.
      environment = {
        etc."libcamera/surface-pro-8/aiqb".source = tuning.blobs;

        systemPackages = singleton surfaceLibcamera;
      };

      boot.kernelPatches = mkAfter [
        {
          name = "surface-pro-8-ov5693-binning";
          patch = ./_patches/ov5693-surface-pro-8-binning.patch;
        }
        {
          name = "surface-pro-8-ov5693-clock-gate";
          patch = ./_patches/ov5693-surface-pro-8-clock-gate.patch;
          structuredExtraConfig = {
            VIDEO_INTEL_IPU6 = module;
          };
        }
        {
          name = "surface-pro-8-ov13858-rotation";
          patch = ./_patches/ov13858-surface-rotation.patch;
        }
        {
          name = "surface-pro-8-ov13858-black-level";
          patch = ./_patches/ov13858-surface-black-level.patch;
        }
      ];

      # Scope the tuned camera stack to the services. Overriding pkgs.libcamera
      # globally also changes application libraries through PipeWire and GStreamer.
      services.pipewire = {
        package = pkgs.pipewire.override { libcamera = surfaceLibcamera; };

        wireplumber = {
          package = pkgs.wireplumber.override {
            pipewire = config.services.pipewire.package;
          };

          extraConfig."10-surface-camera" = {
            "wireplumber.profiles".main."monitor.libcamera" = "wanted";
          };
        };
      };
    };
}
