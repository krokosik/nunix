{
  flake.modules.homeManager.agent-hooks = {
    imports = [
      (
        { config, lib, ... }:
        let
          inherit (lib.attrsets)
            attrValues
            filterAttrs
            genAttrs
            listToAttrs
            mapAttrs
            mapAttrsToList
            nameValuePair
            optionalAttrs
            zipAttrsWith
            ;
          inherit (lib.generators) toJSON;
          inherit (lib.lists)
            concatLists
            concatMap
            elem
            filter
            imap0
            singleton
            ;
          inherit (lib.modules) mkIf;
          inherit (lib.options) mkOption;
          inherit (lib.strings)
            concatMapStrings
            removePrefix
            stringToCharacters
            toLower
            toUpper
            ;
          inherit (lib.types)
            attrsOf
            coercedTo
            ints
            listOf
            nullOr
            str
            submodule
            ;

          harnesses = [
            "claude-code"
            "codex"
          ];

          # Codex normalizes these before hashing, so declarations must already match:
          # a 1 s default and 3 s cap (codex-rs/hooks/src/events/session_end.rs), and
          # matchers dropped (matcher_pattern_for_event, events/common.rs).
          codexShortTimeoutEvents = [
            "SessionEnd"
            "Interrupt"
          ];
          codexShortTimeoutMax = 3;
          codexMatcherlessEvents = [
            "PreModelRequest"
            "PostModelRequest"
            "UserPromptSubmit"
            "Stop"
            "Interrupt"
          ];

          codexConfigPath = "${config.home.sessionVariables.CODEX_HOME}/config.toml";

          # PreToolUse -> pre_tool_use, the label Codex uses in hook trust keys.
          snakeCase =
            name:
            removePrefix "_" (
              concatMapStrings (
                char: if char != toLower char && char == toUpper char then "_${toLower char}" else char
              ) (stringToCharacters name)
            );

          # { Event = [ hook ]; } for one harness. Hook sets are visited in name order,
          # so the Codex group indices below are stable.
          eventsFor =
            harness:
            filterAttrs (_: hooks: hooks != [ ]) (
              mapAttrs (
                _: hooks:
                map (hook: hook // { command = hook.command.${harness}; }) (
                  filter (hook: hook.command.${harness} != null) hooks
                )
              ) (zipAttrsWith (_: concatLists) (attrValues config.nunix.agentHooks))
            );

          # Claude Code and Codex share this matcher-group shape.
          toGroup =
            {
              matcher,
              timeout,
              command,
              ...
            }:
            optionalAttrs (matcher != null) { inherit matcher; }
            // {
              hooks = singleton (
                {
                  type = "command";
                  inherit command;
                }
                // optionalAttrs (timeout != null) { inherit timeout; }
              );
            };

          # Codex runs a user-layer hook only when hooks.state holds the hash of its
          # normalized declaration: SHA-256 over sorted, compact JSON of
          # { event_name, matcher, hooks = [ handler ] } with None fields dropped and
          # the default timeout filled in (codex-rs/hooks/src/engine/discovery.rs,
          # hook_hash; codex-rs/config/src/fingerprint.rs, version_for_toml). toJSON
          # sorts keys and emits compact output, which matches serde_json there.
          codexTrustedHash =
            event:
            {
              matcher,
              timeout,
              command,
              ...
            }:
            # lib has no wrapper for hashString, so this one builtin is unavoidable.
            "sha256:"
            + builtins.hashString "sha256" (
              toJSON { } (
                {
                  event_name = snakeCase event;
                  hooks = singleton {
                    async = false;
                    inherit command;
                    timeout =
                      if timeout != null then
                        timeout
                      else if elem event codexShortTimeoutEvents then
                        1
                      else
                        600;
                    type = "command";
                  };
                }
                // optionalAttrs (matcher != null) { inherit matcher; }
              )
            );

          claudeEvents = eventsFor "claude-code";
          codexEvents = eventsFor "codex";

          hookType = submodule {
            options = {
              matcher = mkOption {
                type = nullOr str;
                default = null;
                description = "Tool or source matcher. Null matches everything.";
              };

              timeout = mkOption {
                type = nullOr ints.positive;
                default = null;
                description = "Timeout in seconds. Null keeps each harness's default.";
              };

              command = mkOption {
                type = coercedTo str (command: genAttrs harnesses (_: command)) (submodule {
                  options = genAttrs harnesses (
                    harness:
                    mkOption {
                      type = nullOr str;
                      default = null;
                      description = "Command run by ${harness}. Null skips this harness.";
                    }
                  );
                });
                description = ''
                  Shell command to run. A string applies to every harness; an attrset
                  gives each harness its own command and skips the ones left null.
                '';
              };
            };
          };
        in
        {
          options.nunix.agentInstructions = lib.options.mkOption {
            type = lib.types.listOf lib.types.path;
            default = [ ];
            description = "Instruction files appended to Codex developer context.";
          };

          options.nunix.agentHooks = mkOption {
            type = attrsOf (attrsOf (listOf hookType));
            default = { };
            example = {
              rtk.PreToolUse = singleton {
                matcher = "Bash";
                command = {
                  claude-code = "rtk-rewrite.sh";
                  codex = "rtk hook codex";
                };
              };
            };
            description = ''
              Lifecycle hooks shared by the agent harnesses, keyed by integration name
              and then by event name (PreToolUse, SessionStart, UserPromptSubmit,
              Stop, ...). Claude Code and Codex use the same event names. opencode has
              no command hooks; integrations ship JS plugins for it instead.
            '';
          };

          config = {
            # Declarations Codex would rewrite get a trust hash it never matches, and
            # their hooks silently stay untrusted, so reject them here instead.
            assertions = concatLists (
              mapAttrsToList (
                event: hooks:
                concatMap (
                  { matcher, timeout, ... }:
                  [
                    {
                      assertion =
                        !(elem event codexShortTimeoutEvents) || timeout == null || timeout <= codexShortTimeoutMax;
                      message = "nunix.agentHooks: Codex caps ${event} hook timeouts at ${toString codexShortTimeoutMax}s.";
                    }
                    {
                      assertion = !(elem event codexMatcherlessEvents) || matcher == null;
                      message = "nunix.agentHooks: Codex ignores matchers on ${event} hooks; drop the matcher.";
                    }
                  ]
                ) hooks
              ) codexEvents
            );

            # Codex also loads hooks.json, which installers such as `rtk init --codex`
            # and herdr edit. Owning it as an empty, read-only file drops their stale
            # entries and keeps every hook declared here.
            home.file."${config.home.sessionVariables.CODEX_HOME}/hooks.json" =
              mkIf config.programs.codex.enable
                {
                  text = toJSON { } { hooks = { }; };
                  force = true;
                };

            programs = {
              claude-code.settings.hooks = mkIf (claudeEvents != { }) (mapAttrs (_: map toGroup) claudeEvents);

              codex.settings = {
                features.hooks = mkIf (codexEvents != { }) true;

                hooks = mkIf (codexEvents != { }) (
                  mapAttrs (_: map toGroup) codexEvents
                  // {
                    state = listToAttrs (
                      concatLists (
                        mapAttrsToList (
                          event: hooks:
                          imap0 (
                            index: hook:
                            nameValuePair "${codexConfigPath}:${snakeCase event}:${toString index}:0" {
                              trusted_hash = codexTrustedHash event hook;
                            }
                          ) hooks
                        ) codexEvents
                      )
                    );
                  }
                );
              };
            };
          };
        }

      )
    ];
  };
}
