{
  flake.modules.homeManager.restic =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.strings) escapeShellArg;
      vault = "${config.xdg.userDirs.documents}/vault";
      repository = "${config.xdg.stateHome}/restic/vault";
    in
    {
      sops.secrets.restic_vault_password.key = "restic/vault_password";

      services.restic = {
        enable = true;
        backups.vault = {
          paths = singleton vault;
          inherit repository;
          passwordFile = config.sops.secrets.restic_vault_password.path;
          initialize = true;
          extraBackupArgs = singleton "--skip-if-unchanged";
          pruneOpts = [
            "--keep-daily 30"
            "--keep-weekly 8"
            "--keep-monthly 6"
          ];
          runCheck = true;
          timerConfig = {
            OnCalendar = "daily";
            Persistent = true;
            RandomizedDelaySec = "1h";
          };
          backupPrepareCommand = /* bash */ ''
            vault=${escapeShellArg vault}
            if [[ ! -d "$vault/.obsidian" ]]; then
              echo "Vault is missing its .obsidian directory: $vault" >&2
              exit 1
            fi

            shopt -s globstar nullglob
            notes=("$vault"/**/*.md)
            if (( ''${#notes[@]} == 0 )); then
              echo "Vault has no Markdown notes: $vault" >&2
              exit 1
            fi
          '';
        };
      };
    };

  flake.modules.nixos.restic-proton =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
      inherit (lib.modules) mkBefore mkIf;
      coreutils = getExe' pkgs.coreutils;
      rcloneConfigFile = "/var/lib/restic-proton/rclone.conf";
      seedFile = config.sops.secrets.restic_proton_rclone_config.path or null;
    in
    {
      environment.systemPackages = singleton pkgs.rclone;
      sops.secrets.restic_proton_password = { };

      services.restic.backups.proton = {
        inherit rcloneConfigFile;
        rcloneOptions.ask-password = false;
        passwordFile = config.sops.secrets.restic_proton_password.path;
        initialize = true;
        createWrapper = true;
        extraBackupArgs = singleton "--skip-if-unchanged";
      };

      systemd.services.restic-backups-proton = {
        path = singleton pkgs.rclone;
        unitConfig.ConditionPathExists = if seedFile == null then rcloneConfigFile else seedFile;
        serviceConfig = {
          StateDirectory = "restic-proton";
          StateDirectoryMode = "0700";
          UMask = "0077";
          LoadCredential = mkIf (seedFile != null) "rclone.conf:${seedFile}";
          ExecStartPre = mkIf (seedFile != null) (
            mkBefore (
              singleton (
                pkgs.writeShellScript "seed-proton-rclone-config" /* bash */ ''
                  set -euo pipefail
                  source="$CREDENTIALS_DIRECTORY/rclone.conf"
                  target="$STATE_DIRECTORY/rclone.conf"
                  stamp="$STATE_DIRECTORY/rclone.seed"
                  test -s "$source"
                  read -r digest _ < <(${coreutils "sha256sum"} < "$source")

                  # Keep the mutable config so rclone can reuse its Proton session.
                  if [[ -s "$target" && -r "$stamp" && "$(< "$stamp")" == "$digest" ]]; then
                    exit 0
                  fi

                  temporary="$(${coreutils "mktemp"} --directory --tmpdir="$STATE_DIRECTORY" .rclone.XXXXXXXX)"
                  trap '${coreutils "rm"} --recursive --force "$temporary"' EXIT
                  ${coreutils "install"} --mode=0600 "$source" "$temporary/rclone.conf"
                  printf '%s\n' "$digest" > "$temporary/rclone.seed"
                  ${coreutils "mv"} --force "$temporary/rclone.conf" "$target"
                  ${coreutils "mv"} --force "$temporary/rclone.seed" "$stamp"
                ''
              )
            )
          );
        };
      };

      mkObservabilityServices.restic-proton.units = singleton "restic-backups-proton.service";
    };
}
