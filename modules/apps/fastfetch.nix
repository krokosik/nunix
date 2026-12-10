let
  inherit (builtins) fromJSON;

  borderColor = fromJSON "\"\\u001b[90m\"";
in
{
  flake.modules.homeManager.fastfetch = {
    programs.fastfetch = {
      enable = true;
      settings = {
        "$schema" = "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json";
        logo.padding = {
          top = 5;
          right = 6;
        };
        modules = [
          "break"
          {
            type = "custom";
            format = "${borderColor}┌──────────────────────Hardware──────────────────────┐";
          }
          {
            type = "host";
            key = " PC";
            keyColor = "green";
          }
          {
            type = "cpu";
            key = "│ ├";
            showPeCoreCount = true;
            keyColor = "green";
          }
          {
            type = "gpu";
            key = "│ ├";
            detectionMethod = "pci";
            keyColor = "green";
          }
          {
            type = "display";
            key = "│ ├󱄄";
            keyColor = "green";
          }
          {
            type = "disk";
            key = "│ ├󰋊";
            keyColor = "green";
          }
          {
            type = "memory";
            key = "│ ├";
            keyColor = "green";
          }
          {
            type = "swap";
            key = "└ └󰓡 ";
            keyColor = "green";
          }
          {
            type = "custom";
            format = "${borderColor}└────────────────────────────────────────────────────┘";
          }
          "break"
          {
            type = "custom";
            format = "${borderColor}┌──────────────────────Software──────────────────────┐";
          }
          {
            type = "os";
            key = "󰣇 OS";
            keyColor = "yellow";
          }
          {
            type = "kernel";
            key = "│ ├";
            keyColor = "yellow";
          }
          {
            type = "packages";
            key = "│ ├󰏖";
            keyColor = "yellow";
          }
          {
            type = "shell";
            key = "└ └";
            keyColor = "yellow";
          }
          "break"
          {
            type = "kernel";
            key = "│ ├";
            keyColor = "blue";
          }
          {
            type = "wm";
            key = "│ ├";
            keyColor = "blue";
          }
          {
            type = "de";
            key = " DE";
            keyColor = "blue";
          }
          {
            type = "terminal";
            key = "│ ├";
            keyColor = "blue";
          }
          {
            type = "packages";
            key = "│ ├󰏖";
            keyColor = "blue";
          }
          {
            type = "wmtheme";
            key = "│ ├󰉼";
            keyColor = "blue";
          }
          {
            type = "terminalfont";
            key = "└ └";
            keyColor = "blue";
          }
          {
            type = "custom";
            format = "${borderColor}└────────────────────────────────────────────────────┘";
          }
          "break"
          {
            type = "custom";
            format = "${borderColor}┌────────────────Age / Uptime / Update───────────────┐";
          }
          {
            type = "command";
            key = "󱦟 OS Age";
            keyColor = "magenta";
            text = "birth_install=$(stat --format=%W /); current=$(date +%s); time_progression=$((current - birth_install)); days_difference=$((time_progression / 86400)); echo $days_difference days";
          }
          {
            type = "uptime";
            key = "󱫐 Uptime";
            keyColor = "magenta";
          }
          {
            type = "custom";
            format = "${borderColor}└────────────────────────────────────────────────────┘";
          }
          "break"
        ];
      };
    };
  };
}
