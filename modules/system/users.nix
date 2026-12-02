{
  flake.modules.nixos.users =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.attrsets) genAttrs listToAttrs;
      inherit (lib.lists) elem singleton;
      inherit (lib.options) mkOption;
      inherit (lib.types) listOf strMatching;

      extraUserPasswordSecret = username: "extra_user_password_hash_${username}";
      extraUserPasswordSecrets = listToAttrs (
        map (username: {
          name = extraUserPasswordSecret username;
          value = {
            key = "login_password_hashes/${username}";
            neededForUsers = true;
          };
        }) config.extraUsers
      );
    in
    {
      options.extraUsers = mkOption {
        type = listOf (strMatching "^[a-z_][a-z0-9_-]*$");
        default = [ ];
        description = ''
          Additional interactive users receiving the shared configuration.
          Each user requires a password hash under login_password_hashes/<username>
          in the host's encrypted secrets.yaml.
        '';
      };

      config = {
        assertions = singleton {
          assertion = !(elem config.nunix.self.user config.extraUsers);
          message = "The primary username must not also appear in extraUsers";
        };

        sops.secrets = {
          login_password_hash.neededForUsers = true;
        }
        // extraUserPasswordSecrets;

        programs.fish.enable = true;

        users = {
          mutableUsers = false;

          defaultUserShell = pkgs.fish;

          users = {
            root = {
              hashedPasswordFile = config.sops.secrets.login_password_hash.path; # Create with: echo -n "password" | mkpasswd -s
            };

            ${config.nunix.self.user} = {
              isNormalUser = true;
              group = config.nunix.self.user;
              extraGroups = [
                "libvirtd"
                "networkmanager"
                "users"
                "wheel"
                "input"
              ];
              uid = 1000;
              hashedPasswordFile = config.sops.secrets.login_password_hash.path; # Create with: echo -n "password" | mkpasswd -s
              # keys: id_ed25519.pub
              openssh.authorizedKeys.keys = singleton "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMKb4VxsZXBODsfl98C8eP4ofNQxrDv//KhhAhOLyRd2 krokosik@legion";
            };
          }
          // genAttrs config.extraUsers (username: {
            isNormalUser = true;
            group = username;
            extraGroups = [
              "networkmanager"
              "users"
            ];
            hashedPasswordFile = config.sops.secrets.${extraUserPasswordSecret username}.path;
          });

          groups = {
            ${config.nunix.self.user}.gid = 1000;
          }
          // genAttrs config.extraUsers (_: { });
        };

      };
    };
}
