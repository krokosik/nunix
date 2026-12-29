{ inputs, ... }:
{
  flake.modules.nixos.ssh =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.attrsets) filterAttrs mapAttrs mapAttrsToList;
      inherit (lib.strings) concatStrings;

      # Only devices accepting SSH carry a pinned host key
      sshHosts = filterAttrs (_: { hostKey, ... }: hostKey != null) config.nunix.hosts;
      hostNamesOf = name: { tailscale, ... }: [
        name
        "${name}.${config.constants.tailnetDomain}"
        tailscale.ipv4
        tailscale.ipv6
      ];
    in
    {
      programs.ssh = {
        knownHosts = mapAttrs (name: host: {
          hostNames = hostNamesOf name host;
          publicKey = host.hostKey;
        }) sshHosts;

        extraConfig = concatStrings (
          mapAttrsToList (
            name:
            { user, tailscale, ... }:
            /* sshconfig */ ''
              Host ${name} ${name}.${config.constants.tailnetDomain}
                HostName ${tailscale.ipv4}
                User ${user}
                StrictHostKeyChecking yes
            ''
          ) sshHosts
        );
      };
    };

  flake.modules.nixos.nix-build-credentials =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.lists) singleton;
      inherit (lib.meta) getExe';
    in
    {
      programs.ssh = {
        knownHosts.github = {
          hostNames = singleton "github.com";
          publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
        };
        extraConfig = /* sshconfig */ ''
          # Keep the secrets repository separate from ordinary GitHub SSH traffic.
          Host github-secrets
            HostName github.com
            HostKeyAlias github.com
            User git
            IdentityFile /home/${config.nunix.self.user}/.ssh/id_ed25519
            IdentitiesOnly yes
        '';
      };

      sops.secrets.nix_access_token.sopsFile = "${inputs.my-secrets}/desktop/secrets.yaml";
      nix.extraOptions = /* conf */ ''
        !include ${config.sops.secrets.nix_access_token.path}
      '';

      # The user fetches private flake inputs with a dedicated GitHub deploy key.
      systemd.services.generate-user-ssh-key = {
        description = "Generate SSH key for ${config.nunix.self.user}";
        wantedBy = singleton "multi-user.target";
        serviceConfig = {
          Type = "oneshot";
          User = config.nunix.self.user;
          Group = config.nunix.self.user;
          UMask = "0077";
        };
        script = /* bash */ ''
          keyFile="/home/${config.nunix.self.user}/.ssh/id_ed25519"

          ${getExe' pkgs.coreutils "install"} --directory --mode=700 "$(dirname "$keyFile")"

          if [ ! -f "$keyFile" ]; then
            ${getExe' pkgs.openssh "ssh-keygen"} -q -t ed25519 -N "" -f "$keyFile"
          fi

          if [ ! -f "$keyFile.pub" ]; then
            ${getExe' pkgs.openssh "ssh-keygen"} -y -f "$keyFile" > "$keyFile.pub"
            ${getExe' pkgs.coreutils "chmod"} 644 "$keyFile.pub"
          fi
        '';
      };
    };
}
