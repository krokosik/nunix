{
  flake.modules.nixos.run0 =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib.modules) mkIf;
    in
    {
      environment.variables.NH_ELEVATION_STRATEGY = "run0";

      security = {
        sudo.enable = false;

        run0 = {
          enable = true;
          sudo-shim.enable = true;
          persistentAuth.enable = true;
        };

        polkit = {
          enable = true;

          extraConfig = mkIf config.security.run0.wheelNeedsPassword /* javascript */ ''
            polkit.addRule(function(action, subject) {
              if (action.id == "org.freedesktop.systemd1.manage-units" &&
                  subject.isInGroup("wheel")) {
                return polkit.Result.AUTH_ADMIN_KEEP;
              }
            });
          '';
        };
      };
    };
}
