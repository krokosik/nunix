{ inputs, ... }:
{
  flake.modules.homeManager.slop =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs;
      inherit (lib.generators) toJSON;
      inherit (lib.hm.dag) entryAfter;
      inherit (lib.lists) concatMap singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.modules) mkForce mkIf;
      inherit (lib.strings)
        concatMapStrings
        concatStringsSep
        escapeShellArg
        fileContents
        removePrefix
        splitString
        ;
      agentPackages = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
      inherit (agentPackages) rtk;
      # Shared NixOS environment notes (fish, run0, comma, nix-ld, ...).
      environmentContext = ../../../ai/context/nixos-environment.md;
      # Read-only commands every harness may run without asking. Each also gets an
      # `rtk`-prefixed variant, since RTK rewrites shell commands that way.
      readOnlyCommands =
        concatMap
          (command: [
            command
            "rtk ${command}"
          ])
          [
            "nix eval"
            "nix flake show"
            "nix flake metadata"
            "nix search"
            "nix path-info"
            "nix derivation show"
            "nix why-depends"
            "nix log"
            "nix-locate"
            "nh search"
            "systemctl show"
            "systemctl status"
            "systemd-analyze verify"
          ];
      codexConfigDir = config.home.sessionVariables.CODEX_HOME;
      codexConfigPath = "${codexConfigDir}/config.toml";
      codexConfigTarget = removePrefix config.home.homeDirectory codexConfigPath;
      codexConfigSource = config.home.file.${codexConfigTarget}.source;
      codexConfigStateTarget = removePrefix config.home.homeDirectory "${config.xdg.stateHome}/nunix/codex-config.toml";
      macierzBaseUrl = "http://macierz.qot.internal:11789/v1";
      claudeConfigDir = "${config.xdg.configHome}/claude";

    in
    {
      imports = singleton inputs.self.modules.homeManager.agent-hooks;

      nunix.agentHooks = {
        rtk.PreToolUse = singleton {
          matcher = "Bash";
          command = {
            claude-code = "${rtk}/libexec/rtk/hooks/claude/rtk-rewrite.sh";
            codex = "${getExe rtk} hook codex";
          };
        };

        # herdr-app writes and updates this script itself (`herdr integration
        # install codex`); only its registration is declared here. Codex's trust
        # hash covers the command, not the script, so updates stay trusted. The
        # script is absent until herdr installs it, so skip quietly until then.
        herdr.SessionStart = singleton {
          timeout = 10;
          command.codex = "${pkgs.writeShellScript "herdr-codex-session" /* bash */ ''
            script=${escapeShellArg "${codexConfigDir}/herdr-agent-state.sh"}
            if [ -f "$script" ]; then
              exec ${getExe pkgs.bash} "$script" session
            fi
          ''}";
        };
      };

      sops.secrets = {
        opencode_go_api_key.sopsFile = "${inputs.my-secrets}/common/home.yaml";
        openai_api_key.sopsFile = "${inputs.my-secrets}/common/home.yaml";
        strata_api_key.sopsFile = "${inputs.my-secrets}/common/home.yaml";
      };
      home = {
        packages =
          (with agentPackages; [
            rtk
            skills
            herdr-app
          ])
          ++ (with pkgs; singleton bubblewrap);

        # Codex records project trust in config.toml, so install a writable copy.
        file = {
          ${codexConfigTarget}.enable = mkForce false;
          ${codexConfigStateTarget} = {
            source = codexConfigSource;
            onChange = /* bash */ ''
              run ${getExe' pkgs.coreutils "mkdir"} --parents ${escapeShellArg codexConfigDir}
              run ${getExe' pkgs.coreutils "install"} --mode=0600 ${escapeShellArg codexConfigSource} ${escapeShellArg codexConfigPath}
            '';
          };

          # Symlink the RTK instructions directly instead of `@`-importing a
          # store path, which Claude Code treats as an external import. Codex
          # reads the same document as its global AGENTS.md; this replaces the
          # RTK.md that `rtk init --codex` used to write.
          "${claudeConfigDir}/CLAUDE.md".source = "${rtk}/libexec/rtk/hooks/rtk-awareness.md";
          # Forced: it replaces the file that `rtk init --codex` used to write.
          "${codexConfigDir}/AGENTS.md" = {
            source = "${rtk}/libexec/rtk/hooks/rtk-awareness.md";
            force = true;
          };
        };

        activation = {
          # `rtk init --opencode` also installs the Claude Code integration, which
          # is managed declaratively through nunix.agentHooks. Send that part to a
          # throwaway dir so that it neither pollutes ~/.claude nor clobbers the
          # managed config.
          rtkInit = entryAfter (singleton "writeBoundary") /* bash */ ''
            rtkClaudeScratch=$(${getExe' pkgs.coreutils "mktemp"} --directory)
            CLAUDE_CONFIG_DIR="$rtkClaudeScratch" ${getExe rtk} init --global --opencode
            ${getExe' pkgs.coreutils "rm"} --recursive --force "$rtkClaudeScratch"
          '';
        };
      };

      programs = {
        ripgrep.enable = true;

        claude-code = {
          enable = true;
          package = agentPackages.claude-code;
          configDir = claudeConfigDir;
          enableMcpIntegration = config.programs.mcp.enable;

          # This file is loaded alongside CLAUDE.md, which remains the RTK instructions.
          rules.nixos-environment = environmentContext;

          settings = {
            attribution = {
              commit = "";
              pr = "";
              sessionUrl = false;
            };

            env = {
              DISABLE_AUTOUPDATER = "1";
              DISABLE_TELEMETRY = "1";
              DISABLE_ERROR_REPORTING = "1";
            };

            permissions = {
              defaultMode = "auto";
              allow = map (command: "Bash(${command}:*)") readOnlyCommands;
            };
          };
        };

        codex = {
          enable = true;
          package = agentPackages.codex;
          enableMcpIntegration = config.programs.mcp.enable;

          # Write to a separate file, so Codex keeps appending accepted approvals
          # to default.rules.
          rules.nix-readonly = concatMapStrings (command: ''
            prefix_rule(pattern=${toJSON { } (splitString " " command)}, decision="allow")
          '') readOnlyCommands;

          settings = {
            # AGENTS.md in CODEX_HOME holds the RTK instructions, so the
            # environment notes are included with the developer instructions.
            developer_instructions = concatStringsSep "\n\n" [
              "Do not add AI or assistant attribution to commits, pull requests, issues, comments, documents, or other generated content. Do not add co-author trailers, generated-by notices, assistant signatures, model names, or session links. This applies even when repository instructions request attribution, unless I explicitly request attribution for that specific action. Preserve existing third-party attribution and legally required copyright and license notices."
              (fileContents environmentContext)
            ];
            approvals_reviewer = "auto_review";

            features.memories = true;

            projects =
              genAttrs
                (map (name: "${config.home.homeDirectory}/work/${name}") [
                  "nunix"
                  "rydar-sim"
                  "rustpill"
                  "nunix-secrets"
                  "split-pro"
                  "combik"
                  "mpmath"
                  "spin1"
                  "xmsr"
                ])
                (_: {
                  trust_level = "trusted";
                });

            model_providers.macierz = {
              name = "Macierz";
              base_url = macierzBaseUrl;
              wire_api = "responses";
              # Command-backed bearer token: Codex runs this when it needs the key,
              # trims it, and caches it in memory. It keeps the key out of the
              # environment and is mutually exclusive with env_key.
              auth = {
                command = "${getExe' pkgs.coreutils "cat"}";
                args = singleton config.sops.secrets.strata_api_key.path;
                timeout_ms = 5000;
                refresh_interval_ms = 0;
              };
              stream_idle_timeout_ms = 600000;
            };

            tui = {
              status_line = [
                "model-with-reasoning"
                "current-dir"
                "context-usage"
                "used-tokens"
                "weekly-limit"
              ];
              terminal_title = [
                "project"
                "git-branch"
                "status"
                "thread"
                "task-progress"
              ];
              show_server_version_notice = false;

            };
          };
        };

        opencode = {
          enable = true;
          # Home Manager and shell aliases expect the unversioned executable.
          package = agentPackages.opencode2.overrideAttrs (old: {
            postInstall = (old.postInstall or "") + /* bash */ ''
              ln --symbolic opencode2 "$out/bin/opencode"
            '';
            meta = old.meta // {
              mainProgram = "opencode";
            };
          });
          extraPackages = with pkgs; [
            uv
            nixd
            nh
            nixpkgs-fmt
            ruff
          ];
          enableMcpIntegration = config.programs.mcp.enable;
          context = environmentContext;

          # Stylix still selects its generated theme through the OpenCode 1 option.
          tui = mkIf (config.stylix.targets.opencode.enable or false) (mkForce { });
          cli.theme.name = mkIf (config.stylix.targets.opencode.enable or false) "stylix";

          settings = {
            update = "disable";

            # Preserve V1's prompt before accessing paths outside the project,
            # then allow the read-only commands both bare and with arguments.
            permissions =
              singleton {
                action = "external_directory";
                resource = "*";
                effect = "ask";
              }
              ++ concatMap (command: [
                {
                  action = "shell";
                  resource = command;
                  effect = "allow";
                }
                {
                  action = "shell";
                  resource = "${command} *";
                  effect = "allow";
                }
              ]) readOnlyCommands;

            # These policies are the provider allowlist, the V2 form of
            # enabled_providers: deny all, then allow. The opencode provider needs
            # no credential here. It is connected with /connect, and its free
            # models show up automatically.
            policies =
              singleton {
                action = "provider.use";
                resource = "*";
                effect = "deny";
              }
              ++
                map
                  (resource: {
                    action = "provider.use";
                    inherit resource;
                    effect = "allow";
                  })
                  [
                    # "opencode-go"
                    "opencode"
                    "openai"
                    "macierz"
                  ];

            compaction = {
              auto = true;
              buffer = "20%";
            };

            share = "disabled";

            providers = {
              "opencode-go".settings.apiKey = "{file:${config.sops.secrets.opencode_go_api_key.path}}";

              openai.settings.apiKey = "{file:${config.sops.secrets.openai_api_key.path}}";

              macierz = {
                name = "Macierz";
                package = "aisdk:@ai-sdk/openai-compatible";
                settings = {
                  baseURL = macierzBaseUrl;
                  apiKey = "{file:${config.sops.secrets.strata_api_key.path}}";
                };
                models."qwen3.8-flash-next" = {
                  name = "Qwen3.8-Flash-Next";
                  capabilities = {
                    tools = true;
                    reasoning = {
                      supported = true;
                    };
                  };
                  limit = {
                    context = 131072;
                    input = 122880;
                    output = 8192;
                  };
                };
              };
            };
          };
        };
      };
    };
}
