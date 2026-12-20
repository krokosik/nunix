{
  flake.modules.nixos.fleet-ci =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (config.systemd.services.nunix-build-all.serviceConfig) StateDirectory CacheDirectory;
      # Shared by the builder and the deployer, which reuses the builder's checkout and caches
      hardening = {
        Type = "oneshot";
        User = config.nunix.self.user;
        UMask = "0077";
        TimeoutStartSec = "infinity";
        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectHome = "read-only";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
      };
      environment = {
        NUNIX_REPOSITORY = "https://github.com/krokosik/nunix";
        NUNIX_BRANCH = "main";
        GIT_TERMINAL_PROMPT = "0";
        GIT_SSH_COMMAND = "${getExe' pkgs.openssh "ssh"} -o BatchMode=yes -o StrictHostKeyChecking=yes";
      };
    in
    {
      systemd = {
        timers.nunix-build-all = {
          description = "Build every nunix host daily, with updated inputs on Sundays";
          wantedBy = singleton "timers.target";
          timerConfig = {
            OnCalendar = "*-*-* 04:00:00";
            Persistent = true;
          };
        };

        services.nunix-build-all = {
          description = "Fetch nunix and build every host without deploying";
          wants = singleton "network-online.target";
          after = [
            "network-online.target"
            "generate-user-ssh-key.service"
          ];
          onSuccess = singleton "nunix-deploy-servers.service";
          path =
            singleton config.nix.package
            ++ (with pkgs; [
              git
              jq
              openssh
              coreutils
            ]);
          inherit environment;
          serviceConfig = hardening // {
            StateDirectory = "nunix-build-all";
            StateDirectoryMode = "0700";
            CacheDirectory = "nunix-build-all";
            CacheDirectoryMode = "0700";
          };
          script = /* bash */ ''
            set -euo pipefail
            export XDG_CACHE_HOME="$CACHE_DIRECTORY"
            export XDG_STATE_HOME="$STATE_DIRECTORY"
            export XDG_DATA_HOME="$STATE_DIRECTORY/data"
            checkout="$STATE_DIRECTORY/checkout"
            mkdir --parents "$STATE_DIRECTORY/results"

            if [ ! -d "$checkout/.git" ]; then
              git init --quiet "$checkout"
              git -C "$checkout" remote add origin "$NUNIX_REPOSITORY"
            fi
            git -C "$checkout" remote set-url origin "$NUNIX_REPOSITORY"
            git -C "$checkout" fetch --no-tags --depth=1 origin "$NUNIX_BRANCH"
            git -C "$checkout" checkout --force --detach FETCH_HEAD

            # WEEKLY INPUT UPDATE
            # On Sundays, build new inputs. The commit stays in this checkout and is never pushed.
            if [ "$(date +%u)" -eq 7 ]; then
              inputsJson=$(nix eval --json --file "$checkout/flake.nix" \
                --apply 'flake: builtins.attrNames (builtins.removeAttrs flake.inputs [ "my-secrets" ])')
              inputLines=$(jq --exit-status --raw-output '.[]' <<< "$inputsJson")
              mapfile -t inputs <<< "$inputLines"
              # With no inputs named, Nix would also update my-secrets.
              nix flake update --accept-flake-config --flake "$checkout" "''${inputs[@]}"
              if git -C "$checkout" diff --quiet -- flake.lock; then
                printf 'Flake inputs already up to date\n'
              else
                git -C "$checkout" \
                  -c user.name="nunix fleet CI" \
                  -c user.email=${config.constants.systemEmail} \
                  commit --quiet --message "update: Update flake inputs" -- flake.lock
              fi
            fi

            printf 'Building nunix revision %s\n' "$(git -C "$checkout" rev-parse HEAD)"

            hostNames=$(nix eval --json --no-update-lock-file --accept-flake-config \
              "$checkout#nixosConfigurations" --apply 'hosts: builtins.attrNames hosts')
            hostLines=$(jq --exit-status --raw-output '.[]' <<< "$hostNames")
            # Bash builtin; mapfile has no long options
            mapfile -t hosts <<< "$hostLines"

            failed=()
            for host in "''${hosts[@]}"; do
              printf '\nBuilding host %s\n' "$host"
              # The daemon defaults would run 20 jobs on all 20 cores each, exhausting
              # memory until earlyoom, which prefers nix, kills this client.
              if nix build --keep-going --no-update-lock-file --accept-flake-config \
                --max-jobs 4 --cores 6 \
                --out-link "$STATE_DIRECTORY/results/$host" \
                "$checkout#nixosConfigurations.$host.config.system.build.toplevel"; then
                printf 'Build succeeded: %s\n' "$host"
              else
                failed+=("$host")
                printf 'Build failed: %s\n' "$host" >&2
              fi
            done

            if [ "''${#failed[@]}" -ne 0 ]; then
              printf 'Failed hosts: %s\n' "''${failed[*]}" >&2
              exit 1
            fi
            printf '\nAll host builds succeeded.\n'
          '';
        };

        # Runs only after every host built. deploy-rs rolls back failed activations
        services.nunix-deploy-servers = {
          description = "Deploy the freshly built nunix revision to the servers";
          wants = singleton "network-online.target";
          after = [
            "network-online.target"
            "nunix-build-all.service"
          ];
          # Only reachable via a fresh successful build. A manual start could deploy a stale checkout
          unitConfig.RefuseManualStart = true;

          # 1 attempt + 3 retries. The window outlasts all attempts so the counter never resets mid-run
          startLimitBurst = 4;
          startLimitIntervalSec = 6 * 60 * 60;
          path =
            singleton config.nix.package
            ++ (with pkgs; [
              deploy-rs
              git
              openssh
            ]);
          inherit environment;
          serviceConfig = hardening // {
            Restart = "on-failure";
            RestartSec = "2min";
            inherit StateDirectory;
            StateDirectoryMode = "0700";
            inherit CacheDirectory;
            CacheDirectoryMode = "0700";
          };
          script = /* bash */ ''
            set -euo pipefail
            export XDG_CACHE_HOME=/var/cache/${CacheDirectory}
            export XDG_STATE_HOME=/var/lib/${StateDirectory}
            export XDG_DATA_HOME="$XDG_STATE_HOME/data"
            checkout="$XDG_STATE_HOME/checkout"
            printf 'Deploying nunix revision %s\n' "$(git -C "$checkout" rev-parse HEAD)"

            deploy --skip-checks --targets "$checkout#anubis" "$checkout#osiris"
          '';
        };
      };
    };
}
