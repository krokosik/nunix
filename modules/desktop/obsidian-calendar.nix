{ config, ... }:
let
  hm = config.flake.modules.homeManager;
in
{
  flake.modules.nixos.obsidian-calendar = { config, lib, ... }: {
    home-manager.users.${config.nunix.self.user}.imports = lib.lists.singleton hm.obsidian-calendar;
  };
  flake.modules.homeManager.obsidian-calendar = { config, lib, ... }: {
    imports = lib.lists.singleton hm.dcal-export;
    services.dcal-export = {
      enable = true;
      requireDaemonUnit = false;
      outputFile = "${config.xdg.userDirs.documents}/vault/SYSTEM/CALENDAR/events.json";
    };
  };
}
