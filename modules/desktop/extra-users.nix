{
  flake.modules.nixos.extra-users =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs;
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe getExe';
      inherit (lib.strings) concatMapStringsSep;

      flatpakExe = getExe pkgs.flatpak;
      install = getExe' pkgs.coreutils "install";
      chown = getExe' pkgs.coreutils "chown";
      dmsHyprlandConfig = pkgs.callPackage (
        { runCommand }:
        runCommand "dms-hyprland-config" { } /* bash */ ''
          mkdir --parents "$out"
          cp "${pkgs.dux-shell.src}/core/internal/config/embedded/hypr-colors.lua" "$out/colors.lua"
          cp "${pkgs.dux-shell.src}/core/internal/config/embedded/hypr-outputs.lua" "$out/outputs.lua"
          cp "${pkgs.dux-shell.src}/core/internal/config/embedded/hypr-layout.lua" "$out/layout.lua"
          cp "${pkgs.dux-shell.src}/core/internal/config/embedded/hypr-cursor.lua" "$out/cursor.lua"
          cp "${pkgs.dux-shell.src}/core/internal/config/embedded/hypr-binds.lua" "$out/binds.lua"
          cp "${pkgs.dux-shell.src}/core/internal/config/embedded/hypr-binds-user.lua" "$out/binds-user.lua"
          cp "${pkgs.dux-shell.src}/core/internal/config/embedded/hypr-windowrules.lua" "$out/windowrules.lua"
          substituteInPlace "$out/binds.lua" \
            --replace-fail '{{TERMINAL_COMMAND}}' 'uwsm-app -- ghostty'
        ''
      ) { };
      legacyDmsFiles = [
        "dms/settings.json"
        "dms/zen.css"
        "hypr/dms/binds.conf"
        "hypr/dms/colors.conf"
        "hypr/dms/cursor.conf"
        "hypr/dms/layout.conf"
        "hypr/dms/outputs.conf"
        "hypr/dms/windowrules.conf"
      ];
      dmsLuaFiles = [
        "binds.lua"
        "binds-user.lua"
        "colors.lua"
        "cursor.lua"
        "layout.lua"
        "outputs.lua"
        "windowrules.lua"
      ];
      dmsFiles = legacyDmsFiles ++ map (file: "hypr/dms/${file}") dmsLuaFiles;
      initializePrimaryDms = /* bash */ ''
        ${install} \
          --directory \
          --owner=${config.nunix.self.user} \
          --group=${config.nunix.self.user} \
          --mode=0700 \
          "/home/${config.nunix.self.user}/.config/hypr/dms"

        # install --directory owns the final directory, but not parents it creates.
        ${chown} --no-dereference ${config.nunix.self.user}:${config.nunix.self.user} \
          "/home/${config.nunix.self.user}/.config" \
          "/home/${config.nunix.self.user}/.config/hypr"

        ${concatMapStringsSep "\n" (file: /* bash */ ''
          copy_if_missing \
            "${dmsHyprlandConfig}/${file}" \
            "/home/${config.nunix.self.user}/.config/hypr/dms/${file}" \
            "${config.nunix.self.user}"
        '') dmsLuaFiles}
      '';
      seedDmsConfig = username: /* bash */ ''
        ${install} \
          --directory \
          --owner=${username} \
          --group=${username} \
          --mode=0700 \
          "/home/${username}/.config/dms" \
          "/home/${username}/.config/hypr/dms"

        ${chown} --no-dereference ${username}:${username} \
          "/home/${username}/.config" \
          "/home/${username}/.config/hypr"

        ${concatMapStringsSep "\n" (file: /* bash */ ''
          copy_if_missing \
            "/home/${config.nunix.self.user}/.config/${file}" \
            "/home/${username}/.config/${file}" \
            "${username}"
        '') dmsFiles}
      '';
    in
    {
      home-manager.users = genAttrs config.extraUsers (username: {
        home = {
          username = username;
          homeDirectory = "/home/${username}";

          packages = with pkgs; [
            flatpak
            bazaar
          ];
        };

        programs.fish.shellAliases.flatpak = "${flatpakExe} --user";

        systemd.user.services.flatpak-repo = {
          Unit.Description = "Add the per-user Flathub remote";
          Service = {
            Type = "oneshot";
            ExecStart = "${flatpakExe} remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo";
          };
          Install.WantedBy = singleton "default.target";
        };
      });

      system.activationScripts.seedExtraUserDms = {
        deps = singleton "users";
        text = /* bash */ ''
          copy_if_missing() {
            local source="$1"
            local destination="$2"
            local owner="$3"

            # Preserve each user's existing pre-2.0 preferences until DMS migrates
            # them. The primary user may not have started the new shell yet either.
            if [[ "$destination" == */.config/dms/* ]]; then
              local legacy_destination="''${destination/\/.config\/dms\//\/.config\/DankMaterialShell\/}"
              if [[ -f "$legacy_destination" ]]; then
                return
              fi
              if [[ ! -f "$source" ]]; then
                source="''${source/\/.config\/dms\//\/.config\/DankMaterialShell\/}"
              fi
            fi

            if [[ -f "$source" && ! -e "$destination" ]]; then
              ${install} \
                --owner="$owner" \
                --group="$owner" \
                --mode=0600 \
                "$source" \
                "$destination"
            fi
          }

          ${initializePrimaryDms}

          ${concatMapStringsSep "\n" seedDmsConfig config.extraUsers}
        '';
      };
    };
}
