{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  inherit (lib.generators) mkLuaInline toLua;
  inherit (lib.lists) genList;
  inherit (lib.meta) getExe getExe';

  voxtype = getExe config.programs.voxtype.package;
  dcal = getExe osConfig.programs.dux-calendar.package;
  xdgOpen = getExe' pkgs.xdg-utils "xdg-open";
  browser = "zen-beta";
  editor = "codium";
  lua = mkLuaInline;
  luaValue = toLua { multiline = false; };
  mkBind = keys: dispatcher: options: {
    _args = [
      keys
      (lua dispatcher)
      (lua (luaValue options))
    ];
  };
  mkExecBind =
    keys: command: description:
    mkBind keys "hl.dsp.exec_cmd(${luaValue command})" { inherit description; };
  mkMoveWorkspaceBind =
    key: direction: description:
    mkBind "SUPER + SHIFT + ALT + ${key}" /* lua */ ''
      function()
        hl.dispatch(hl.dsp.workspace.move({
          workspace = hl.get_active_workspace().id,
          monitor = ${luaValue direction},
        }))
      end
    '' { inherit description; };
  workspaceBindings = genList (
    index:
    let
      keycode = toString (10 + index);
      workspace = toString (index + 1);
    in
    mkBind "SUPER + SHIFT + ALT + code:${keycode}"
      "hl.dsp.window.move({ workspace = ${workspace}, follow = false })"
      { description = "Move window silently to workspace ${workspace}"; }
  ) 10;
in
{
  desktop.hyprland.bindings = [
    # APPLICATION LAUNCHERS
    (mkExecBind "SUPER + SHIFT + F" "uwsm-app -- ${xdgOpen} ${config.home.homeDirectory}"
      "File manager"
    )
    (mkExecBind "SUPER + SHIFT + B" "uwsm-app -- ${browser}" "Browser")
    (mkExecBind "SUPER + SHIFT + ALT + B" "setsid uwsm-app -- ${browser} --private-window"
      "Browser (private)"
    )
    (mkExecBind "SUPER + SHIFT + N" "uwsm-app -- ${editor}" "Editor")
    (mkExecBind "SUPER + SHIFT + C" "${dcal} show" "Dux Calendar")
    (mkExecBind "SUPER + SHIFT + T" "dms ipc call widget toggle cpuUsage" "Activity")
    (mkExecBind "SUPER + SHIFT + G" "launch-or-focus '^[Bb]eeper(texts)?$' -- beeper" "Beeper")
    (mkExecBind "SUPER + SHIFT + O" "launch-or-focus '^md\\.obsidian\\.Obsidian$' -- obsidian"
      "Obsidian"
    )
    (mkExecBind "SUPER + SHIFT + M"
      "launch-or-focus '^[Mm]attermost([\\.-][Dd]esktop)?$' -- mattermost-desktop"
      "Mattermost"
    )
    (mkExecBind "SUPER + CTRL + W" "dms ipc call widget toggle controlCenterButton" "WiFi")
    (mkExecBind "SUPER + CTRL + B" "dms ipc call widget toggle controlCenterButton" "Bluetooth")

    # POMODORO
    (mkExecBind "SUPER + CTRL + P" "dms ipc call pomodoroTimer toggleTimer" "Start or pause Pomodoro")
    (mkExecBind "SUPER + CTRL + SHIFT + P" "dms ipc call pomodoroTimer resetTimer" "Reset Pomodoro")
    (mkExecBind "SUPER + ALT + P" "dms ipc call pomodoroTimer startWork" "Start Pomodoro work session")
    (mkExecBind "SUPER + ALT + B" "dms ipc call pomodoroTimer startShortBreak"
      "Start Pomodoro short break"
    )
    (mkExecBind "SUPER + CTRL + ALT + B" "dms ipc call pomodoroTimer startLongBreak"
      "Start Pomodoro long break"
    )

    # WORKSPACE MANAGEMENT
    (mkBind "SUPER + S" ''hl.dsp.workspace.toggle_special("scratchpad")'' {
      description = "Toggle scratchpad";
    })
    (mkBind "SUPER + ALT + S"
      ''hl.dsp.window.move({ workspace = "special:scratchpad", follow = false })''
      { description = "Move window to scratchpad"; }
    )
    (mkBind "SUPER + CTRL + TAB" ''hl.dsp.focus({ workspace = "previous" })'' {
      description = "Former workspace";
    })
    (mkMoveWorkspaceBind "LEFT" "l" "Move workspace to left monitor")
    (mkMoveWorkspaceBind "RIGHT" "r" "Move workspace to right monitor")
    (mkMoveWorkspaceBind "UP" "u" "Move workspace to up monitor")
    (mkMoveWorkspaceBind "DOWN" "d" "Move workspace to down monitor")
    (mkBind "SUPER + SHIFT + code:20" "hl.dsp.window.resize({ x = 0, y = -100, relative = true })" {
      description = "Shrink window up";
    })
    (mkBind "SUPER + SHIFT + code:21" "hl.dsp.window.resize({ x = 0, y = 100, relative = true })" {
      description = "Expand window down";
    })
    (mkBind "SUPER + BACKSPACE" ''hl.dsp.window.set_prop({ prop = "opaque", value = "toggle" })'' {
      description = "Toggle window transparency";
    })

    # DICTATION
    (mkBind "SUPER + period" "hl.dsp.exec_cmd(${luaValue "${voxtype} record start"})" {
      description = "Start dictation";
    })
    (mkBind "SUPER + period" "hl.dsp.exec_cmd(${luaValue "${voxtype} record stop"})" {
      description = "Finish dictation";
      release = true;
      # Stop even when Super is released before period.
      ignore_mods = true;
      # Let ordinary period key events reach the focused application.
      non_consuming = true;
    })
  ]
  ++ workspaceBindings;

}
