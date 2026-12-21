{
  inputs,
  config,
  lib,
  ...
}:
let
  inherit (lib.attrsets) mapAttrs;
  inherit (lib.generators) toJSON;
  inherit (lib.lists) singleton;
in
{
  imports = singleton inputs.my-secrets.flakeModules.tailscalePolicy;

  perSystem =
    { pkgs, lib, ... }:
    let
      inherit (lib.meta) getExe;
    in
    {
      packages.tailscale-policy = pkgs.writeShellApplication {
        name = "tailscale-policy";
        runtimeInputs = with pkgs; [
          nix
          sops
        ];
        text = /* bash */ ''
          export SSL_CERT_FILE="''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}"
          export NUNIX_POLICY_SECRETS=${inputs.my-secrets}
          export NUNIX_POLICY_ARGUMENTS=${
            pkgs.writeText "tailscale-policy-arguments.json" (
              toJSON { } (
                config.nunix.tailscalePolicy
                // {
                  hosts = mapAttrs (_: host: host.tailscale.ipv4) config.nunix.hosts;
                }
              )
            )
          }
          exec ${getExe pkgs.uv} run --offline --script ${../../scripts/tailscale-policy.py} "$@"
        '';
      };
    };
}
