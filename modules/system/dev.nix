{
  flake.modules.nixos.dev =
    { pkgs, ... }:
    {
      programs.nix-ld = {
        enable = true;
        # put whatever libraries you think you might need
        # nix-ld includes a strong sane-default as well
        # in addition to these
        libraries = with pkgs; [
          # SOME BINARY PYTHON EXTENSIONS / CTYPES USERS
          libffi

          # AUDIO FOR EXTERNAL BINARIES VIA PIPEWIRE'S PULSEAUDIO SERVICE
          libpulseaudio

          # --- QT / PYQT RUNTIME DEPENDENCIES ---
          glib
          dbus

          fontconfig
          freetype

          libglvnd
          libxkbcommon

          # WAYLAND PLATFORM PLUGIN
          wayland

          # X11 / XCB PLATFORM PLUGIN AND FALLBACK
          libx11
          libxext
          libxi
          libxrender
          libxcb

          libxcb
          libxcb-util
          libxcb-cursor
          libxcb-image
          libxcb-keysyms
          libxcb-render-util
          libxcb-wm

          # gpu
          vulkan-loader
        ];
      };

      # FUSE-backed /bin and /usr/bin resolving names via the caller's PATH, so
      # FHS shebangs like #!/bin/bash in third-party scripts work.
      services.envfs.enable = true;

      environment = {
        systemPackages = with pkgs; [
          nixd
          nixfmt
          nix-tree
          ruff # replace with uv managed in 26.11
          uv
          nodejs
          corepack
          rustup

          # generic tools that it's annoying to not have
          stdenv.cc
          gcc
          pkg-config
          gnumake
          cmake
          ninja
        ];
        # For uv tool installs to work
        localBinInPath = true;
      };

      home-manager.sharedModules = [
        {
          programs = {
            direnv = {
              enable = true;
              nix-direnv.enable = true;
              silent = true;
            };

            uv = {
              enable = true;

              settings = {
                python-preference = "only-managed";
              };

              # wait for 26.11
              # tool = {
              #   packages = [
              #     "ruff"
              #     "poetry"
              #     "basedpyright"
              #     "jupyter"
              #     "pre-commit"
              #   ];
              #   prune = true;
              # };
            };

            poetry.settings.virtualenvs = {
              create = true;
              in-project = true;
              use-poetry-python = false;
            };
          };
        }
      ];
    };
}
