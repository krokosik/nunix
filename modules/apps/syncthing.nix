{ inputs, ... }:
{
  flake.modules.homeManager.syncthing =
    {
      config,
      lib,
      ...
    }:

    let
      inherit (lib.attrsets)
        filterAttrs
        mapAttrs
        mapAttrs'
        nameValuePair
        ;
      inherit (lib.lists) singleton;
      inherit (lib.strings) concatLines removePrefix;
      devices = [
        "lindbladian"
        "khonsu"
        "horus"
        "isis"
      ];

      folders = {
        vault = {
          path = "${config.xdg.userDirs.documents}/vault";
          inherit devices;
          id = "7nqdz-vurey";

          # Obsidian rewrites these on every device, which causes sync conflicts.
          # The Android phone's .stignore is not managed here, keep it in sync by hand.
          ignorePatterns = [
            "/.obsidian/workspace.json"
            "/.obsidian/workspace-mobile.json"
            "/.obsidian/plugins/novel-word-count/data.json"
            "/.obsidian/plugins/custom-sort/data.json"
            "/.obsidian/plugins/iconic/data.json*"
            # (?d): Syncthing may delete these when they block removing a directory.
            "(?d)*.sync-conflict-*"
          ];
        };

        dms-hypr = {
          path = "${config.xdg.configHome}/hypr/dms";
          inherit devices;
          id = "a9heq-yzbov";

          ignorePatterns = [
            "outputs.conf"
            "outputs.lua"
          ];
        };

        dms = {
          path = "${config.xdg.configHome}/dms";
          inherit devices;
          id = "e3hvo-mqvsu";
        };

        dfiles = {
          path = "${config.xdg.configHome}/dfiles";
          inherit devices;
          id = "dfiles-ui-settings";

          ignorePatterns = [
            "!/ui-settings.json"
            "*"
          ];
        };

        agent-memory = {
          # One writer per file: each machine appends only to its own log.
          path = "${config.nunix.agentMemory.directory}/log";
          devices = [
            "lindbladian"
            "horus"
            "isis"
          ];
          id = "agent-memory";

          ignorePatterns = singleton "/.*.jsonl.*";
        };

        dcal = {
          path = "${config.xdg.configHome}/dankcal";
          inherit devices;
          id = "dcal-ui-settings";

          ignorePatterns = [
            "!/ui-settings.json"
            "*"
          ];
        };
      };

      # Stable 26.05 HM doesn't know about ignorePatterns. Evaluate on 26.11+.
      syncthingFolders = mapAttrs (_: folder: removeAttrs folder (singleton "ignorePatterns")) folders;

      # Generate .stignore for folders that define ignorePatterns.
      ignoreFiles = mapAttrs' (
        _: folder:
        nameValuePair "${removePrefix "${config.home.homeDirectory}/" folder.path}/.stignore" {
          text = concatLines folder.ignorePatterns;
        }
      ) (filterAttrs (_: folder: folder ? ignorePatterns) folders);
    in
    {
      sops.secrets = {
        syncthing_key = { };
        syncthing_cert = { };
        syncthing_password.sopsFile = "${inputs.my-secrets}/common/home.yaml";
      };

      services.syncthing = {
        enable = true;

        key = config.sops.secrets.syncthing_key.path;
        cert = config.sops.secrets.syncthing_cert.path;

        guiCredentials = {
          username = config.home.username;
          passwordFile = config.sops.secrets.syncthing_password.path;
        };

        settings = {
          options = {
            relaysEnabled = false;
            urAccepted = 3;
          };

          devices = {
            khonsu.id = "YLQZWQ7-DUKD2EP-CMXTWES-ZPFSP75-CYV7J3L-5OCMT6Q-ATCSN3Y-OJAUOAB";
            lindbladian.id = "JK6J5IF-GCC2C6T-3FG7G3Z-IKEH5FX-IXVDAEM-CD3RWC4-7EP2NVT-D3Y3FAT";
            horus.id = "K3O7KTE-DNJI5ER-XVDOVZK-I5TSY5Z-P2WRORE-QK57BHA-RM55CIL-NVA6UAM";
            isis.id = "F4A6FSM-WHSWT36-PI7A4XW-IDR3FL3-7TORBUX-M5THI4Z-56Z3KIW-ZTSODQX";
          };

          folders = syncthingFolders;
        };
      };

      home.file = ignoreFiles;
    };
}
