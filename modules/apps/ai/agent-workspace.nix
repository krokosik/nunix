{ inputs, ... }:
{
  flake.modules.homeManager.agent-workspace =
    {
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.licenses) mit;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;
      inherit (lib.strings) makeBinPath makeLibraryPath;

      agentWorkspace =
        pkgs.callPackage
          (
            {
              lib,
              stdenv,
              fetchurl,
              fetchzip,
              autoPatchelfHook,
              makeWrapper,
              installAgentSkills,
              writeShellScriptBin,
              bubblewrap,
              xvfb,
              openbox,
              xdotool,
              xauth,
              xdpyinfo,
              xprop,
              ffmpeg,
              xclip,
              util-linux,
              procps,
              coreutils,
              bash,
              chromium,
              xterm,
              tmux,
              xdg-utils,
              kdePackages,
              xwayland,
              dbus,
              wl-clipboard,
              hyprland,
              grim,
              wtype,
              libxcb,
              libxkbcommon,
              wayland,
              libGL,
              vulkan-loader,
              fontconfig,
              freetype,
            }:
            let
              runtimePath = makeBinPath [
                xvfb
                openbox
                xdotool
                xauth
                xdpyinfo
                xprop
                ffmpeg
                xclip
                util-linux
                procps
                coreutils
                bash
                chromium
                xterm
                tmux
                xdg-utils
                kdePackages.kwin
                kdePackages.kservice
                kdePackages.libkscreen
                xwayland
                dbus
                wl-clipboard
                hyprland
                grim
                wtype
              ];
              # Upstream's restricted mount namespace assumes an FHS system.
              workspaceBubblewrap = writeShellScriptBin "bwrap" /* bash */ ''
                exec ${getExe bubblewrap} \
                  --ro-bind /nix/store /nix/store \
                  --setenv PATH "${runtimePath}:$PATH" \
                  "$@"
              '';
            in
            stdenv.mkDerivation (finalAttrs: {
              pname = "agent-workspace-linux";
              version = "0.5.1";

              src = fetchurl {
                url = "https://github.com/agent-sh/agent-workspace-linux/releases/download/v${finalAttrs.version}/agent-workspace-linux-x86_64-unknown-linux-gnu";
                hash = "sha256-EMRNkmGTz8vrGBjl2m7O/rMKtga6HJ6LrBbDEmCXCAI=";
              };

              skillSrc = fetchzip {
                url = "https://codeload.github.com/agent-sh/agent-workspace-linux/tar.gz/refs/tags/v${finalAttrs.version}";
                extension = "tar.gz";
                hash = "sha256-NaaUTwcbi7LbD9RferiXdxWwt0BgvibcrPuVgI8OnLc=";
              };

              nativeBuildInputs = [
                autoPatchelfHook
                makeWrapper
                installAgentSkills
              ];
              buildInputs = [
                stdenv.cc.cc.lib
                libxcb
                libxkbcommon
              ];

              dontUnpack = true;
              dontBuild = true;
              dontStrip = true;
              dontInstallAgentSkills = true;

              installPhase = /* bash */ ''
                runHook preInstall

                # KWin's NixOS patch strips .name-wrapped when authorizing desktop entries.
                # Upstream authorizes its current executable, so keep that path unchanged.
                install -D --mode=755 "$src" "$out/bin/.agent-workspace-linux-unwrapped"
                installSkill "$skillSrc/skills/agent-workspace-linux"
                makeWrapper "$out/bin/.agent-workspace-linux-unwrapped" "$out/bin/agent-workspace-linux" \
                  --prefix PATH : "${makeBinPath (singleton workspaceBubblewrap)}:${runtimePath}" \
                  --prefix LD_LIBRARY_PATH : ${
                    makeLibraryPath [
                      libxkbcommon
                      wayland
                      libGL
                      vulkan-loader
                      fontconfig
                      freetype
                    ]
                  }

                runHook postInstall
              '';

              meta = {
                description = "Isolated Linux desktop workspaces for AI agents over MCP";
                homepage = "https://github.com/agent-sh/agent-workspace-linux";
                license = mit;
                platforms = singleton "x86_64-linux";
                mainProgram = "agent-workspace-linux";
              };
            })
          )
          {
            inherit (inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system})
              installAgentSkills
              ;
          };
    in
    {
      imports = singleton inputs.self.modules.homeManager.agent-skills;

      home.packages = singleton agentWorkspace;

      programs.mcp.servers.agent-workspace = {
        enabled = false;
        command = getExe agentWorkspace;
        args = singleton "mcp";
        env_vars = [
          "DBUS_SESSION_BUS_ADDRESS"
          "DISPLAY"
          "WAYLAND_DISPLAY"
          "XAUTHORITY"
          "XDG_RUNTIME_DIR"
          "XDG_CURRENT_DESKTOP"
          "XDG_CONFIG_HOME"
          "XDG_DATA_HOME"
          "XDG_STATE_HOME"
          "AGENT_WORKSPACE_PERMISSIONS"
        ];
      };

      nunix.agentSkills.sources.agent-workspace-linux = "${agentWorkspace}/share/skills/agent-workspace-linux/agent-workspace-linux";
    };
}
