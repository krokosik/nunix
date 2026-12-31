{ config, lib, ... }:
let
  hm = config.flake.modules.homeManager;
  inherit (lib.lists) singleton;
in
{
  flake.modules.homeManager.obsidian-calendar =
    { config, ... }:
    {
      imports = singleton hm.dcal-export;
      services.dcal-export = {
        requireDaemonUnit = false;
        outputFile = "${config.xdg.userDirs.documents}/vault/SYSTEM/CALENDAR/events.json";
      };
    };
}
