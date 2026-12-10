{ ... }:
{
  flake.modules.homeManager.hyprland-primary-monitor =
    { config, lib, ... }:
    let
      inherit (lib.generators) mkLuaInline toLua;
      inherit (lib.lists) head imap0;
      inherit (lib.modules) mkIf;
      inherit (lib.options) mkOption;
      inherit (lib.strings) escapeShellArg;
      inherit (lib.types) listOf str;

      monitors = config.desktop.hyprland.primaryMonitors;
      luaValue = toLua { multiline = false; };
    in
    {
      options.desktop.hyprland.primaryMonitors = mkOption {
        type = listOf str;
        default = [ ];
        description = ''
          Hyprland monitor descriptions in workspace order. Workspaces start at 1,
          with the first description also receiving startup focus.
        '';
      };

      config = mkIf (monitors != [ ]) {
        wayland.windowManager.hyprland.settings = {
          workspace_rule = imap0 (index: monitor: {
            workspace = luaValue (index + 1);
            monitor = "desc:${monitor}";
            default = true;
          }) monitors;

          on._args = [
            "hyprland.start"
            (mkLuaInline /* lua */ ''
              function()
                hl.exec_cmd(${luaValue "hyprctl dispatch focusmonitor ${escapeShellArg "desc:${head monitors}"}"})
                hl.exec_cmd("hyprctl dispatch workspace 1")
              end
            '')
          ];
        };
      };
    };
}
