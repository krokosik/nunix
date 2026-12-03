{
  flake.modules.nixos.pipewire =
    { lib, pkgs, ... }:
    let
      inherit (lib.lists) singleton;
    in
    {
      # as per https://wiki.nixos.org/wiki/PipeWire
      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa = {
          enable = true;
          support32Bit = true;
        };
        pulse.enable = true;
        wireplumber = {
          enable = true;

          # Keep Bluetooth headsets on stereo playback without call-profile negotiation.
          extraConfig."90-playback-only" = {
            "monitor.bluez.properties"."bluez5.roles" = singleton "a2dp_source";
          };
        };

        extraLadspaPackages = with pkgs; [
          rnnoise-plugin.ladspa
          ladspaPlugins # Provides the sc4m compressor for the AGC stage
        ];

        extraConfig.pipewire = {
          "98-crackling-fix" = {
            "context.properties" = {
              "default.clock.quantum" = 800;
              "default.clock.min-quantum" = 512;
              "default.clock.max-quantum" = 1024;
              "default.clock.rate" = 48000;
              "default.clock.allowed-rates" = singleton 48000;
            };
          };
          "99-input-denoising" = {
            "context.modules" = singleton {
              name = "libpipewire-module-filter-chain";
              flags = singleton "nofail";
              args = {
                "node.description" = "Noise Canceling Source";
                "media.name" = "Noise Canceling Source";
                "filter.graph" = {
                  nodes = [
                    {
                      # 1. HIGH-PASS FILTER: CUTS LOW-END FAN RUMBLE (<140HZ) BEFORE RNNOISE PROCESSES IT
                      type = "builtin";
                      label = "bq_highpass";
                      name = "hpf";
                      control = {
                        "Freq" = 140.0;
                      };
                    }
                    {
                      # 2. SPLITTER: DUPLICATES THE SIGNAL FOR THE DRY/WET MIXER
                      type = "builtin";
                      label = "copy";
                      name = "split";
                    }
                    {
                      # 3. RNNOISE: THE CORE AI DENOISER
                      type = "ladspa";
                      name = "rnnoise";
                      plugin = "librnnoise_ladspa";
                      label = "noise_suppressor_mono";
                      control = {
                        "VAD Threshold (%)" = 95.0;
                        "VAD Grace Period (ms)" = 1200;
                        "Retroactive VAD Grace (ms)" = 100;
                      };
                    }
                    {
                      # 4. MIXER: COMBINES DRY (GAIN 1) AND WET/FILTERED (GAIN 2)
                      # Default is set to 100% filtered.
                      type = "builtin";
                      label = "mixer";
                      name = "mix";
                      control = {
                        "Gain 1" = 0.0;
                        "Gain 2" = 1.0;
                      };
                    }
                    {
                      # 5. AGC (SC4 COMPRESSOR): EVENS OUT VOLUME SO NEAR/FAR SPEECH SOUNDS CONSISTENT
                      type = "ladspa";
                      name = "agc";
                      plugin = "sc4m_1916";
                      label = "sc4m";
                      control = {
                        "RMS/peak" = 0.0;
                        "Attack time (ms)" = 15.0;
                        "Release time (ms)" = 500.0;
                        "Threshold level (dB)" = -26.0;
                        "Ratio (1:n)" = 8.0;
                        "Knee radius (dB)" = 10.0;
                        "Makeup gain (dB)" = 8.0;
                      };
                    }
                  ];
                  links = [
                    {
                      output = "hpf:Out";
                      input = "split:In";
                    }
                    {
                      output = "split:Out";
                      input = "rnnoise:Input";
                    }
                    {
                      output = "split:Out";
                      input = "mix:In 1";
                    }
                    {
                      output = "rnnoise:Output";
                      input = "mix:In 2";
                    }
                    {
                      output = "mix:Out";
                      input = "agc:Input";
                    }
                  ];
                  inputs = singleton "hpf:In";
                  outputs = singleton "agc:Output";
                };
                "capture.props" = {
                  "node.name" = "capture.rnnoise_source";
                  "node.passive" = true;
                  "audio.rate" = 48000;
                };
                "playback.props" = {
                  "node.name" = "rnnoise_source";
                  "media.class" = "Audio/Source";
                  "audio.rate" = 48000;
                };
              };
            };
          };
        };
      };
    };
}
