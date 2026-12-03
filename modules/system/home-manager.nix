{ inputs, config, ... }:
let
  flakeConfig = config;
in
{
  flake.modules.nixos.home-manager =
    { config, pkgs, ... }:
    {
      imports = [ inputs.home-manager.nixosModules.home-manager ];

      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;

        # TODO(dendritic): remove once no module needs extraSpecialArgs
        extraSpecialArgs = {
          inherit inputs;
          inherit (inputs.self) outputs;
          inherit pkgs;
        };

        # These modules apply to every Home Manager user. Private and desktop
        # modules are imported per host for the primary user only
        sharedModules = [
          inputs.sops-nix.homeManagerModules.sops
          flakeConfig.flake.modules.homeManager.shared-common
        ];

        backupFileExtension = "bak";

        # Shared modules only reach declared users, so always declare the primary one
        users.${config.nunix.self.user} = { };
      };
    };
}
