{ ... }:
{
  flake.modules.nixos.surface-cameras =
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
      surfaceLibcamera = pkgs.libcamera.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + /* bash */ ''
          # Packed Bayer causes CSI-2 FIFO overflows on this Surface's IPU6.
          substituteInPlace src/libcamera/pipeline/simple/simple.cpp \
            --replace-fail '!curCfgPacked && newCfgPacked' 'curCfgPacked && !newCfgPacked'

          # The Surface rear driver's flips change the Bayer phase without
          # reporting it. Correct the SoftISP input before debayering and AWB.
          substituteInPlace src/libcamera/pipeline/simple/simple.cpp \
            --replace-fail 'ipa::softisp::IPAConfigInfo configInfo;' '
              if (data->sensor_->model() == "ov13858" && format.code == pipeConfig->code) {
                const Transform transform = config->combinedTransform();
                const BayerFormat bayer = BayerFormat::fromPixelFormat(inputCfg.pixelFormat);
                if (bayer.isValid() && data->sensor_->bayerOrder(transform) == bayer.order)
                  inputCfg.pixelFormat = bayer.transform(transform).toPixelFormat();
              }

              ipa::softisp::IPAConfigInfo configInfo;'

          # Unpacked Bayer can carry invalid high bits on IPU6. Bound indices
          # before lookup so corrupt samples cannot read or write past a table.
          substituteInPlace src/libcamera/software_isp/debayer_cpu.cpp \
            --replace-fail 'blueCcm_[b_]' 'blueCcm_[std::min<unsigned int>(b_, blueCcm_.size() - 1)]' \
            --replace-fail 'greenCcm_[g_]' 'greenCcm_[std::min<unsigned int>(g_, greenCcm_.size() - 1)]' \
            --replace-fail 'redCcm_[r_]' 'redCcm_[std::min<unsigned int>(r_, redCcm_.size() - 1)]' \
            --replace-fail 'blue_[b_]' 'blue_[std::min<unsigned int>(b_, blue_.size() - 1)]' \
            --replace-fail 'green_[g_]' 'green_[std::min<unsigned int>(g_, green_.size() - 1)]' \
            --replace-fail 'red_[r_]' 'red_[std::min<unsigned int>(r_, red_.size() - 1)]'
          substituteInPlace src/libcamera/software_isp/swstats_cpu.cpp \
            --replace-fail 'stats.yHistogram[yVal * SwIspStats::kYHistogramSize / (256 * 256 * (div))]' \
                           'stats.yHistogram[std::min<uint64_t>(yVal * SwIspStats::kYHistogramSize / (256 * 256 * (div)), stats.yHistogram.size() - 1)]'
        '';
        postInstall = (old.postInstall or "") + /* bash */ ''
          install --mode=0644 ${tuning}/*.yaml "$out/share/libcamera/ipa/softisp/"
        '';
      });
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
