{ inputs, ... }:
let
  inherit (inputs.nixpkgs.lib) nixosSystem;
  inherit (inputs.nixpkgs.lib.lists) singleton;
  mkSystem =
    {
      host,
      system ? "x86_64-linux",
    }:
    nixosSystem {
      modules = [
        {
          nixpkgs = {
            hostPlatform = system;
            overlays = singleton inputs.nix-vscode-extensions.overlays.default;
          };
          networking.hostName = host;
        }
        ../_legacy/hosts/${host}/configuration.nix
      ];
      specialArgs = {
        inherit inputs;
        inherit (inputs.self) outputs;
      };
    };
in
{
  flake.nixosConfigurations = {
    osiris = mkSystem { host = "osiris"; };
    anubis = mkSystem {
      host = "anubis";
      system = "aarch64-linux";
    };
    horus = mkSystem { host = "horus"; };
    isis = mkSystem { host = "isis"; };
    lindbladian = mkSystem { host = "lindbladian"; };
  };
}
