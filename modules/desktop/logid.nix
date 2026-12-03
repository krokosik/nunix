{
  flake.modules.nixos.logid =
    { lib, pkgs, ... }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe;
      logidExe = getExe pkgs.logiops;
    in
    {
      environment.etc."logid.cfg".text = /* conf */ ''
        devices: (
        {
            name: "MX Master 3S";
            smartshift: {
                on: true;
                threshold: 30;
                torque: 50;
            };
            hiresscroll: {
                hires: false;
                invert: false;
                target: true;
                up: {
                    mode: "Axis";
                    axis: "REL_WHEEL";
                    axis_multiplier: 2.0;
                };
                down: {
                    mode: "Axis";
                    axis: "REL_WHEEL";
                    axis_multiplier: -2.0;
                };
            };
            thumbwheel: {
                divert: false;
                invert: true;
                left: { mode: "NoPress"; };
                right: { mode: "NoPress"; };
            };
            dpi: 1800;
            buttons: (
                {
                    cid: 0xc3;
                    action: {
                        type: "Gestures";
                        gestures: (
                            {
                                direction: "Up";
                                mode: "OnRelease";
                                action: { type: "Keypress"; keys: ["KEY_UP"]; };
                            },
                            {
                                direction: "Down";
                                mode: "OnRelease";
                                action: { type: "Keypress"; keys: ["KEY_DOWN"]; };
                            },
                            {
                                direction: "Left";
                                mode: "OnRelease";
                                action: {
                                    type: "CycleDPI";
                                    dpis: [400, 600, 800, 1000, 1200, 1400, 1600];
                                };
                            },
                            {
                                direction: "Right";
                                mode: "OnRelease";
                                action: { type: "ToggleSmartshift"; };
                            },
                            {
                                direction: "None";
                                mode: "NoPress";
                            }
                        );
                    };
                },
                {
                    cid: 0xc4;
                    action: { type: "Keypress"; keys: ["KEY_A"]; };
                }
            );
        }
        );
      '';

      systemd.services.logid = {
        description = "Logitech input device daemon";
        wantedBy = singleton "multi-user.target";
        after = singleton "systemd-udev-settle.service";

        serviceConfig = {
          ExecStart = "${logidExe} --config /etc/logid.cfg";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };
    };
}
