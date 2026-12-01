{ inputs, config, ... }:
{
  systems = [
    "x86_64-linux"
    "aarch64-linux"
  ];

  # Provides flake.modules.<class>.<name>
  imports = [ inputs.flake-parts.flakeModules.modules ];

  flake.lib.mkNixos = system: name: {
    ${name} = inputs.nixpkgs.lib.nixosSystem {
      modules = [
        config.flake.modules.nixos.fleet
        config.flake.modules.nixos.disko
        config.flake.modules.generic.constants
        config.flake.modules.nixos.${name}
        {
          nixpkgs.hostPlatform = system;
          nixpkgs.overlays = [ inputs.nix-vscode-extensions.overlays.default ];
          networking.hostName = name;
          home-manager.sharedModules = [ config.flake.modules.generic.constants ];
        }
      ];
      # TODO(dendritic): remove once no module needs specialArgs
      specialArgs = {
        inherit inputs;
        inherit (inputs.self) outputs;
      };
    };
  };
}
