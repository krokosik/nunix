{ inputs, config, ... }:
let
  deployment = import ../_legacy/deploy.nix {
    inherit inputs;
    inherit (config.flake) nixosConfigurations;
    hosts = config.nunix.hosts;
  };
in
{
  flake.deploy = deployment.deploy;

  # The old flake only exposed deploy checks for x86_64-linux
  perSystem =
    { system, lib, ... }:
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") deployment.checks;
    };
}
