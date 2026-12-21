{ inputs, ... }:
{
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
          export NUNIX_POLICY_SECRETS=${inputs.my-secrets}
          exec ${getExe pkgs.uv} run --offline --script ${../../scripts/tailscale-policy.py} "$@"
        '';
      };
    };
}
