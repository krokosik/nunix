{ inputs, ... }:
{
  flake.modules.nixos.sops =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib.lists) singleton;
    in
    {
      imports = [ inputs.sops-nix.nixosModules.sops ];

      # The root-only host identity decrypts per-host system secrets.
      sops = {
        age = {
          sshKeyPaths = singleton "/etc/ssh/ssh_host_ed25519_key";
          keyFile = "/var/lib/sops-nix/key.txt";
          generateKey = true;
        };

        defaultSopsFile = "${inputs.my-secrets}/${config.networking.hostName}/secrets.yaml";

        secrets = {
          # System sops provisions this per-host identity before user sops-nix starts.
          # It decrypts only the host's home.yaml and the intentionally shared home file.
          home_manager_age_key = {
            sopsFile = "${inputs.my-secrets}/${config.networking.hostName}/secrets.yaml";
            owner = config.nunix.self.user;
            mode = "0400";
          };
        };
      };

      environment.systemPackages = singleton pkgs.sops;
    };
}
