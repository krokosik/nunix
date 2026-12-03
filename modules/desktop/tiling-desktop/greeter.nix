{ inputs, ... }:
{
  flake.modules.nixos.tiling-desktop =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkForce;
    in
    {
      imports = singleton inputs.dank-greeter.nixosModules.default;

      programs.dms-greeter = {
        enable = true;
        compositor.name = "hyprland";
        configHome = "/home/${config.nunix.self.user}";
      };

      security.pam.services.greetd = {
        enableGnomeKeyring = true;
        rules.auth.systemd_loadkey = {
          order = config.security.pam.services.greetd.rules.auth.unix-early.order - 10;
          control = "optional";
          modulePath = "${config.systemd.package}/lib/security/pam_systemd_loadkey.so";
        };
      };

      services = {
        gnome.gnome-keyring.enable = true;

        greetd.settings.default_session.user = "greeter";
      };

      systemd.services.greetd = {
        after = singleton "plymouth-quit.service";
        serviceConfig = {
          KeyringMode = mkForce "inherit";
          StandardError = "journal";
        };
      };

      systemd.services."user@" = {
        serviceConfig = {
          StandardOutput = "journal";
          StandardError = "journal";
        };
      };
    };
}
