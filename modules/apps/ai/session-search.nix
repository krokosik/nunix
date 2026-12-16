# Session search: deja-vu indexes the session logs of every harness on this
# machine and serves them to agents over MCP (stdio). Machines exchange their
# redacted, append-only history with `deja sync ssh`, so each one can search
# the sessions of all of them, also offline. Only deja's search and MCP server
# are used: its recall hooks and guidance (`deja install`) inject context
# automatically, which is what made vector memory harmful, so they stay off.
{ inputs, ... }:
{
  flake.modules.homeManager.session-search =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;
      inherit (lib.modules) mkIf;
      inherit (lib.options) mkOption;
      inherit (lib.strings) concatMapStringsSep escapeShellArg makeBinPath;
      inherit (lib.types) listOf str;

      cfg = config.nunix.sessionSearch;
      stateDir = "${config.xdg.dataHome}/deja";

      # deja reads opencode's database through the sqlite3 CLI. The index lives
      # under XDG data instead of ~/.deja, and the daily release check is off
      # because Nix pins the version.
      deja = pkgs.callPackage (
        {
          makeWrapper,
          sqlite,
          symlinkJoin,
        }:
        symlinkJoin {
          name = "deja-vu-wrapped";
          paths = singleton inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.deja-vu;
          nativeBuildInputs = singleton makeWrapper;
          postBuild = /* bash */ ''
            wrapProgram "$out/bin/deja" \
              --prefix PATH : ${makeBinPath (singleton sqlite)} \
              --set-default DEJA_OFFLINE 1 \
              --set-default DEJA_NO_UPDATE_NOTICE 1 \
              --set-default DEJA_INDEX_DIR ${escapeShellArg "${stateDir}/index"} \
              --set-default DEJA_NOTES_FILE ${escapeShellArg "${stateDir}/notes.jsonl"} \
              --set-default DEJA_CONFIG_FILE ${escapeShellArg "${config.xdg.configHome}/deja/config"}
          '';
          meta.mainProgram = "deja";
        }
      ) { };
    in
    {
      options.nunix.sessionSearch.syncPeers = mkOption {
        type = listOf str;
        default = [ ];
        example = [
          "horus"
          "isis"
        ];
        description = ''
          SSH hosts this machine exchanges session history with, both ways, on a
          timer. Set it on one always-on machine only; the others then receive
          each other's history through it.
        '';
      };

      config = {
        home.packages = singleton deja;

        programs = {
          mcp.servers.deja = {
            command = getExe deja;
            args = singleton "mcp";
          };

          # deja keeps what it indexed, but a rebuild reads the raw logs again.
          claude-code.settings.cleanupPeriodDays = 365;
        };

        systemd.user = mkIf (cfg.syncPeers != [ ]) {
          services.deja-sync = {
            Unit.Description = "Exchange agent session history with other machines";
            Service = {
              Type = "oneshot";
              # Desktops are often off: an unreachable peer is skipped, not a
              # failure. A reachable peer that fails to sync fails the unit.
              ExecStart = getExe (
                pkgs.writeShellApplication {
                  name = "deja-sync";
                  runtimeInputs = singleton pkgs.openssh;
                  text = /* bash */ ''
                    ${getExe deja} index --quiet --allow-partial
                    status=0
                    for peer in ${concatMapStringsSep " " escapeShellArg cfg.syncPeers}; do
                      if ! ${getExe pkgs.netcat} -z -w 10 "''${peer#*@}" 22 2>/dev/null; then
                        echo "$peer is offline, skipping"
                        continue
                      fi
                      ${getExe deja} sync ssh "$peer" --both || status=1
                    done
                    exit "$status"
                  '';
                }
              );
            };
          };

          timers.deja-sync = {
            Unit.Description = "Exchange agent session history with other machines";
            Timer = {
              OnCalendar = "hourly";
              Persistent = true;
              RandomizedDelaySec = "5m";
            };
            Install.WantedBy = singleton "timers.target";
          };
        };
      };
    };
}
