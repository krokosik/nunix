{
  flake.modules.nixos.tiling-desktop =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.modules) mkForce;

      greetdRules = config.security.pam.services.greetd.rules;
      keyringModule = "${pkgs.gnome-keyring}/lib/security/pam_gnome_keyring.so";
    in
    {
      services.displayManager.dux-greeter = {
        enable = true;
        compositor.name = "hyprland";
        configHome = "/home/${config.nunix.self.user}";
      };

      # Greetd delegates its default PAM stack to login. Keep keyring setup
      # local to the graphical session and load the boot passphrase before auth.
      security.pam.services.greetd.rules = {
        auth = {
          systemd_loadkey = {
            order = greetdRules.auth.login.order - 10;
            control = "optional";
            modulePath = "${config.systemd.package}/lib/security/pam_systemd_loadkey.so";
          };
          gnome_keyring = {
            order = greetdRules.auth.login.order + 10;
            control = "optional";
            modulePath = keyringModule;
          };
        };
        password.gnome_keyring = {
          order = greetdRules.password.login.order + 10;
          control = "optional";
          modulePath = keyringModule;
          settings.use_authtok = true;
        };
        session.gnome_keyring = {
          order = greetdRules.session.login.order + 10;
          control = "optional";
          modulePath = keyringModule;
          settings.auto_start = true;
        };
      };

      services.gnome.gnome-keyring.enable = true;

      # The previous greeter module recursively assigned this tree to greeter.
      systemd.tmpfiles.settings."10-dms-greeter"."/var/lib/dms-greeter".Z = {
        user = "dms-greeter";
        group = "dms-greeter";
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
