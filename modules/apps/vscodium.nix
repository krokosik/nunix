{
  flake.modules.homeManager.vscodium =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets)
        attrNames
        attrValues
        mapAttrsToList
        optionalAttrs
        ;
      inherit (lib.lists) concatMap remove singleton;
      inherit (lib.hm.dag) entryAfter entryBetween;
      inherit (lib.strings)
        concatStringsSep
        escapeShellArg
        hasPrefix
        removePrefix
        ;
      vscode-extensions = pkgs.nix-vscode-extensions.vscode-marketplace-release;
      open-vsx = pkgs.nix-vscode-extensions.open-vsx-release;
      vscode-extensions-universal = pkgs.nix-vscode-extensions.vscode-marketplace-release-universal;

      # Keep first-install version tracking without opening Dependi's welcome tab.
      withoutDependiWelcome =
        extension:
        extension.overrideAttrs (oldAttrs: {
          postInstall = (oldAttrs.postInstall or "") + /* bash */ ''
            substituteInPlace "$out/share/vscode/extensions/fill-labs.dependi/out/main.js" \
              --replace-fail 'S.appendLine("First install"),_n.render(r),await e.setShownVersion(f.version)' \
              'S.appendLine("First install"),await e.setShownVersion(f.version)'
          '';
        });

      # VSCodium joins these onto $HOME, so they must be relative to it.
      homePrefix = "${config.home.homeDirectory}/";
      dataDir =
        assert hasPrefix homePrefix config.xdg.dataHome;
        removePrefix homePrefix config.xdg.dataHome;
      dataFolder = "${dataDir}/codium";
      sharedDataFolder = "${dataDir}/codium-shared";

      # This trick avoids cluttering $HOME.
      vscodium = pkgs.vscodium.overrideAttrs (oldAttrs: {
        nativeBuildInputs = (oldAttrs.nativeBuildInputs or [ ]) ++ [ pkgs.python3 ];

        postPatch = (oldAttrs.postPatch or "") + /* bash */ ''
          # Remote installs archive local extensions, including Nix's read-only
          # modes. The remote installer must be able to update package.json.
          python3 - <<'EOF'
          import pathlib, re
          bundle = pathlib.Path("resources/app/out/vs/code/electron-utility/sharedProcess/sharedProcessMain.js")
          source = bundle.read_text()
          pattern = r'\.addFile\((\w+)\.localPath,\1\.path,\{compress:\1\.compress\}\)'
          def writable(match):
              item = match[1]
              return (f'.addFile({item}.localPath,{item}.path,{{compress:{item}.compress,'
                      f'mode:(await (await import("node:fs/promises")).stat({item}.localPath)).mode|0o200}})')
          patched, count = re.subn(pattern, writable, source)
          if count != 1:
              raise SystemExit(f"Expected one extension ZIP file writer, found {count}")
          temporary = bundle.with_suffix(".tmp")
          temporary.write_text(patched)
          temporary.replace(bundle)
          EOF

          substituteInPlace resources/app/product.json \
            --replace-fail '"dataFolderName": ".vscode-oss"' \
              '"dataFolderName": "${dataFolder}"' \
            --replace-fail '"sharedDataFolderName": ".vscode-oss-shared"' \
              '"sharedDataFolderName": "${sharedDataFolder}"'

          # Each bundle embeds its own copy of the product configuration, so patch
          # every one that mentions the folders instead of keeping a list in sync.
          bundles=$(grep -rlE 'dataFolderName:"\.vscode-oss(-shared)?"' resources/app/out)
          [ -n "$bundles" ] || { echo "no bundles embed dataFolderName" >&2; exit 1; }
          for bundle in $bundles; do
            sed -i \
              -e 's|sharedDataFolderName:"\.vscode-oss-shared"|sharedDataFolderName:"${sharedDataFolder}"|g' \
              -e 's|dataFolderName:"\.vscode-oss"|dataFolderName:"${dataFolder}"|g' \
              "$bundle"
          done
        '';

        postFixup = (oldAttrs.postFixup or "") + /* bash */ ''
          # The patched bundles no longer match product.json's checksums, which
          # makes the integrity check report the installation as corrupt.
          python3 - "$out/lib/vscode/resources/app" <<'EOF'
          import base64, hashlib, json, pathlib, sys
          app = pathlib.Path(sys.argv[1])
          product = app / "product.json"
          data = json.loads(product.read_text())
          for rel in data.get("checksums", {}):
              digest = hashlib.sha256((app / "out" / rel).read_bytes()).digest()
              data["checksums"][rel] = base64.b64encode(digest).decode().rstrip("=")
          product.write_text(json.dumps(data, indent="\t"))
          EOF

          # The Rust CLI has its own compiled-in default, independent of product.json.
          wrapProgram "$out/lib/vscode/bin/codium-tunnel" \
            --run 'export VSCODE_CLI_DATA_DIR="''${VSCODE_CLI_DATA_DIR:-${config.xdg.dataHome}/codium/cli}"'
        '';
      });

      commonExtensions =
        with vscode-extensions;
        with open-vsx;
        [
          aaron-bond.better-comments
          christian-kohler.path-intellisense
          eamodio.gitlens
          jnoortheen.nix-ide
          mkhl.direnv
          # arrterian.nix-env-selector
          ms-azuretools.vscode-docker
          ms-vscode-remote.vscode-remote-extensionpack
          redhat.vscode-yaml
          tamasfe.even-better-toml
          vscode-icons-team.vscode-icons
          yellpika.latex-input
          sst-dev.opencode
          jeanp413.open-remote-ssh
        ];

      baseSettings = {
        "update.mode" = "none";
        "update.showReleaseNotes" = false;
        "workbench.iconTheme" = "vscode-icons";
        "git.enableSmartCommit" = true;
        "git.confirmSync" = false;
        "git.autofetch" = true;
        "git.mergeEditor" = true;

        "editor.fontLigatures" = true;
        "editor.suggestSelection" = "first";
        "editor.bracketPairColorization.enabled" = true;
        "editor.minimap.enabled" = false;
        "editor.unicodeHighlight.nonBasicASCII" = false;
        "editor.inlineSuggest.enabled" = true;
        "editor.accessibilitySupport" = "off";

        "explorer.confirmDragAndDrop" = false;
        "explorer.confirmDelete" = false;
        "security.workspace.trust.untrustedFiles" = "open";
        "extensions.ignoreRecommendations" = true;
        "vsicons.dontShowNewVersionMessage" = true;
        "vsintellicode.modify.editor.suggestSelection" = "automaticallyOverrodeDefaultValue";

        "window.titleBarStyle" = "native";
        "window.menuStyle" = "custom";
        "window.commandCenter" = false;
        "window.customTitleBarVisibility" = "never";
        "window.menuBarVisibility" = "toggle";
        "workbench.layoutControl.enabled" = false;
        "workbench.secondarySideBar.defaultVisibility" = "hidden";

        "interactiveWindow.executeWithShiftEnter" = true;

        "remote.SSH.connectTimeout" = 1800;
        "remote.SSH.enableX11Forwarding" = false;
        "remote.SSH.useExecServer" = false;
        "remote.SSH.useLocalServer" = false;

        # Expanded by the remote bash installer, using the remote user's XDG home.
        "remote.SSH.serverInstallPath"."*" = "\${XDG_DATA_HOME:-$HOME/.local/share}/codium-server";

        "remote.SSH.serverBinaryName" = "codium-server";
        "remote.SSH.serverDownloadUrlTemplate" =
          "https://github.com/VSCodium/vscodium/releases/download/\${version}\${release}/vscodium-reh-\${os}-\${arch}-\${version}\${release}.tar.gz";
        "remote.SSH.serverVersion" = "latest";
        "remote.SSH.serverValidation" = "force";

        "[yaml]" = {
          "editor.defaultFormatter" = "redhat.vscode-yaml";
        };
        "[dockercompose]" = {
          "editor.insertSpaces" = true;
          "editor.tabSize" = 2;
          "editor.autoIndent" = "advanced";
          "editor.defaultFormatter" = "redhat.vscode-yaml";
        };
        "[github-actions-workflow]" = {
          "editor.defaultFormatter" = "redhat.vscode-yaml";
        };
        "[python]" = {
          "editor.defaultFormatter" = "charliermarsh.ruff";
          "editor.formatOnSave" = true;
        };
        "redhat.telemetry.enabled" = false;
        "gitlens.graph.details.location" = "auto";
        "gitlens.advanced.skipOnboarding" = true;
        "dependi.extras.silenceUpdateMessages" = true;
      };

      cursorHistoryKeybindings = [
        {
          key = "alt+left";
          command = "workbench.action.navigateBack";
          when = "editorTextFocus";
        }
        {
          key = "alt+right";
          command = "workbench.action.navigateForward";
          when = "editorTextFocus";
        }
      ];

      pythonExtensions = with vscode-extensions; [
        charliermarsh.ruff
        astral-sh.ty
        ms-python.python
        ms-python.debugpy
        njpwerner.autodocstring
        ms-toolsai.jupyter
        ms-toolsai.vscode-jupyter-slideshow
        ms-toolsai.jupyter-renderers
        ms-toolsai.jupyter-keymap
        ms-toolsai.vscode-jupyter-cell-tags
      ];

      # these come from https://github.com/nix-community/nix-vscode-extensions/tree/master/extensions
      rustExtensions = with vscode-extensions-universal; [
        rust-lang.rust-analyzer
        (vadimcn.vscode-lldb.override {
          # The pinned extension still reads stdenv.isDarwin in node_deps.nix.
          callPackage =
            path: args:
            pkgs.callPackage path (
              args
              // optionalAttrs (baseNameOf path == "node_deps.nix") {
                stdenv = pkgs.stdenv // {
                  inherit (pkgs.stdenv.hostPlatform) isDarwin;
                };
              }
            );
        })
        (withoutDependiWelcome fill-labs.dependi)
      ];

      latexExtensions = with vscode-extensions; [
        james-yu.latex-workshop
        tecosaur.latex-utilities
        myriad-dreamin.tinymist
        dominikpeters.texpresso-basic
      ];

      profiles = {
        default = {
          extensions = commonExtensions;
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings;
        };

        Arduino = {
          extensions = commonExtensions;
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings // {
            "arduino.additionalUrls" =
              singleton "https://arduino.esp8266.com/stable/package_esp8266com_index.json";
            "arduino.useArduinoCli" = true;
            "cmake.configureOnOpen" = true;
          };
        };

        "C++" = {
          extensions =
            commonExtensions
            ++ (with vscode-extensions; [
              llvm-vs-code-extensions.vscode-clangd
              ms-vscode.cmake-tools
            ]);
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings // {
            "C_Cpp.intelliSenseEngine" = "disabled";
            "cmake.pinnedCommands" = [
              "workbench.action.tasks.configureTaskRunner"
              "workbench.action.tasks.runTask"
            ];
          };
        };

        Python = {
          extensions = commonExtensions ++ pythonExtensions;
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings // {
            "jupyter.runStartupCommands" = [
              "%load_ext autoreload"
              "%autoreload 2"
            ];
            "python.analysis.supportRestructuredText" = true;
            "jupyter.interactiveWindow.creationMode" = "perFile";
            "jupyter.widgetScriptSources" = [
              "jsdelivr.com"
              "unpkg.com"
            ];
            "python.terminal.activateEnvironment" = true;
          };
        };

        Rust = {
          extensions = commonExtensions ++ rustExtensions;
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings;
        };

        "Rust Embedded" = {
          extensions = commonExtensions ++ rustExtensions;
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings;
        };

        Web = {
          extensions =
            commonExtensions
            ++ (with vscode-extensions; [
              bradlc.vscode-tailwindcss
              esbenp.prettier-vscode
              oxc.oxc-vscode
              orta.vscode-jest
              (withoutDependiWelcome fill-labs.dependi)
            ]);
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings // {
            "[css]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
            };
            "[html]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
            };
            "[javascript]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
              "editor.formatOnSave" = true;
            };
            "[json]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
            };
            "[jsonc]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
            };
            "[markdown]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
            };
            "[typescript]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
              "editor.formatOnSave" = true;
            };
            "[typescriptreact]" = {
              "editor.defaultFormatter" = "esbenp.prettier-vscode";
              "editor.formatOnSave" = true;
            };
            "typescript.updateImportsOnFileMove.enabled" = "always";
            "javascript.updateImportsOnFileMove.enabled" = "always";
          };
        };

        Latex = {
          extensions = commonExtensions ++ latexExtensions;
          keybindings = cursorHistoryKeybindings;
          userSettings = baseSettings // {
            "texpresso.syncTeXForwardOnSelection" = true;
            "todo-tree.general.tags" = [
              "BUG"
              "HACK"
              "FIXME"
              "TODO"
              "XXX"
              "[ ]"
              "[x]"
            ];
          };
        };
      };
    in
    {
      programs.vscodium = {
        enable = true;
        package = vscodium;
        profiles = profiles;
      };

      # Keep extension links declarative, but let Codium own profile membership.
      # Home Manager otherwise puts every extensions.json in the read-only store.
      home.file = {
        ".vscode-oss/extensions" = {
          target = "${dataFolder}/extensions";
          recursive = true;
          source = lib.mkForce "${
            pkgs.buildEnv {
              name = "codium-profile-extensions";
              paths = concatMap (profile: profile.extensions) (attrValues config.programs.vscodium.profiles);
            }
          }/share/vscode/extensions";
        };
      }
      // builtins.listToAttrs (
        map (name: {
          name = "${config.xdg.configHome}/VSCodium/User/profiles/${name}/extensions.json";
          value.enable = false;
        }) (remove "default" (attrNames profiles))
      );

      home.activation.mutableCodiumProfiles = entryAfter (singleton "linkGeneration") (
        concatStringsSep "\n" (
          mapAttrsToList (
            name: profile:
            let
              manifest = pkgs.writeText "codium-${name}-extensions.json" (
                pkgs.vscode-utils.toExtensionJson profile.extensions
              );
              target =
                if name == "default" then
                  "${config.xdg.dataHome}/codium/extensions/extensions.json"
                else
                  "${config.xdg.configHome}/VSCodium/User/profiles/${name}/extensions.json";
            in
            /* bash */ ''
              (
                target=${escapeShellArg target}
                if [[ -v DRY_RUN ]]; then
                  verboseEcho "Would merge mutable extension profile $target"
                  exit 0
                fi
                ${pkgs.coreutils}/bin/mkdir --parents -- "$( ${pkgs.coreutils}/bin/dirname -- "$target" )"
                temporary=$(${pkgs.coreutils}/bin/mktemp -- "$target.XXXXXXXX")
                trap '${pkgs.coreutils}/bin/rm --force -- "$temporary"' EXIT
                current="$target"
                [[ -f "$current" ]] || current=${pkgs.writeText "empty-extensions.json" "[]"}
                ${pkgs.jq}/bin/jq --slurp '
                  .[0] as $declared | .[1] as $current |
                  ($declared | map(.identifier.id | ascii_downcase)) as $ids |
                  $declared + [$current[] | select(
                    (.identifier.id | ascii_downcase) as $id | $ids | index($id) | not
                  )]
                ' ${manifest} "$current" > "$temporary"
                ${pkgs.coreutils}/bin/mv --force -- "$temporary" "$target"
              )
            ''
          ) config.programs.vscodium.profiles
        )
      );

      # Recursive home.file linking cannot traverse the previous store symlink.
      # Unlink only that legacy directory; preserve real, writable directories.
      home.activation.migrateCodiumExtensions =
        entryBetween (singleton "linkGeneration") (singleton "writeBoundary")
          /* bash */ ''
            extensions=${escapeShellArg "${config.xdg.dataHome}/codium/extensions"}
            if [[ -L "$extensions" && "$( ${pkgs.coreutils}/bin/readlink -- "$extensions" )" == /nix/store/* ]]; then
              run ${pkgs.coreutils}/bin/rm -- "$extensions"
            fi
          '';

      stylix.targets.vscodium.profileNames = attrNames profiles;
    };
}
