# nunix

NixOS flake for the nunix fleet: `osiris` (homelab server and TV), `anubis` (aarch64 edge server),
`lindbladian` (GPU workstation and build host), `horus` (laptop) and `isis` (Surface tablet).

## Layout

The flake uses the dendritic pattern: every non-`_` `.nix` file under `modules/` is a
flake-parts module loaded by import-tree, and features are aspects
(`flake.modules.<class>.<name>`) that hosts compose by importing. Agent and contributor
rules are in [AGENTS.md](AGENTS.md); each folder has its own `AGENTS.md`:

- [modules/nix](modules/nix/AGENTS.md): flake-parts, `mkNixos`, deploy-rs, rescue ISO, devShell.
- [hosts](hosts/AGENTS.md): one directory per host, and how to add one.
- [modules/system](modules/system/AGENTS.md): base aspects, Home Manager wiring, home declutter log.
- [modules/desktop](modules/desktop/AGENTS.md): desktop base, tiling desktop, workstations, tablet mode.
- [modules/server](modules/server/AGENTS.md): server base and the ingress WireGuard tunnel.
- [modules/services](modules/services/AGENTS.md): homelab services, builder, CI;
  [observability](modules/services/observability/AGENTS.md), [authentik](modules/services/authentik/AGENTS.md).
- [modules/apps](modules/apps/AGENTS.md) and [modules/apps/ai](modules/apps/ai/AGENTS.md): applications and agent tooling.

Common commands are in the `justfile` (`just --list`). Enter the dev shell with `just dev` or `nix develop`.

## Adding a host

See [hosts/AGENTS.md](hosts/AGENTS.md) for the module side. Then:

1. Add sops keys (see the install steps below).
2. Install per [General Install Procedures](#general-install-procedures).

## General Install Procedures

### Tips

1. Generate hostId (for ZFS systems): `head -c4 /dev/urandom | od -A none -t x4`
2. Hetzner VMs apparently require grub instead of systemd-boot (as of 2025-08)
3. Set `user` in the host's `nunix.hosts.<h>` entry (`hosts/<h>/default.nix`) to override the default krokosik.
4. For hosts with automatic secure boot setup (limine), disable secure boot before hand and make sure it is in setup mode if available in UEFI.
5. You can enroll the cryptroot passphrase in TPM2 via if SB is enabled. You should then switch from autologin to greeter auth (also do cryptswap if used). The id can be read by checking which partition is needed using `lsblk -f` and then comparing to symlinks in `/dev/disk/by-id`:
```shell
run0 systemd-cryptenroll \
   --tpm2-device=auto \
   --tpm2-pcrs=0+2+7 \
   /dev/disk/by-id/<partition-id>
```

### Installing using [nixos-anywhere](https://github.com/nix-community/nixos-anywhere/blob/main/docs/quickstart.md)

1. Create new (Ubuntu is fine) cloud server. Add one of the public keys. Adjust
   DNS 'A' records if needed.
2. SSH into the new box and update the disk device name(s) and partition layout
   (if needed) in hosts/<host>/disko-config.nix.
3. Make sure the hostname and username are set in the same way as for the target host, so that connecting via ssh keeps working.
4. Prepare an ssh key and setup secrets in `nunix-secrets`:
```bash
mkdir -p /tmp/nixos-anywhere-extra/etc/ssh
ssh-keygen -t ed25519 -C "root@<hostname>" -N "" -f /tmp/nixos-anywhere-extra/etc/ssh/ssh_host_ed25519_key
cat /tmp/nixos-anywhere-extra/etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age
```
5. Run the `add_host` script in `nunix-secrets` using the hostname and age key as args.
6. Commit the changes in the secrets repo and run `nix flake update my-secrets`.
7. `just deploy-new <host>` to install NixOS and the configuration for the new host.
8. If problems arise, add `--no-reboot` to the above command so you can
   troubleshoot the new install.
9. Once the host boots, get its `~/.ssh/id_ed25519.pub` file and add it to the `nunix-secrets` deploy keys as well as `ssh-keys.nix`

## Secrets Management

Secrets are stored in a private `nunix-secrets` repository pulled in as a flake
input and managed with [sops-nix](https://github.com/Mic92/sops-nix).

- Secrets are YAML files in the `nunix-secrets` repo (`common/secrets.yaml`,
  `<hostname>/secrets.yaml`, `server/secrets.yaml`, etc.)
- Age encryption keys are bootstrapped from host SSH keys
  (`/etc/ssh/ssh_host_ed25519_key`)
- Home Manager userspace secrets are bootstrapped using the system secrets and stored in `home.yml` files

### Editing secrets locally

To configure SOPS to use an SSH private key that corresponds to an age recipient:

```bash
mkdir -p ~/.config/sops/age
read -rsp "Paste the SSH private key, then press Enter: " SSH_KEY
printf '\n' >&2
printf '%s\n' "$SSH_KEY" | ssh-to-age -private-key > ~/.config/sops/age/keys.txt
unset SSH_KEY
chmod 600 ~/.config/sops/age/keys.txt
```

The converted private age identity is used automatically by `sops edit`.

### Tailscale policy

The policy lives in `nunix-secrets/tailscale/policy.nix`, as a Nix attrset.
`just tailscale-policy-render` renders the locked `my-secrets` revision to JSON.
Policy application is manual and independent of NixOS deployment.

Create an OAuth client in the Tailscale admin console with policy-file write
access and its required dependent scopes. See Tailscale's
[scope reference](https://tailscale.com/docs/reference/trust-credentials).
Using `sops edit` from the private checkout, create
`common/tailscale-policy.yaml` with these keys:

```yaml
tailnet: YOUR_TAILNET_ID
client_id: YOUR_OAUTH_CLIENT_ID
client_secret: YOUR_OAUTH_CLIENT_SECRET
```

Save only the SOPS-encrypted file. The existing `common/` creation rule supplies
the recipients. Credentials are decrypted in memory when the command runs;
they are never evaluated by Nix or passed in command-line arguments.
The unencrypted policy is private in Git but readable in the local Nix store.

Preview edits before publishing them:

```fish
just tailscale-policy-render --secrets-dir ../nunix-secrets
just tailscale-policy-test --secrets-dir ../nunix-secrets
just tailscale-policy-diff --secrets-dir ../nunix-secrets
```

Commit and push the private changes, then run `nix flake update my-secrets`.
Review the locked policy with `just tailscale-policy-diff`, validate it with
`just tailscale-policy-test`, and explicitly apply it with
`just tailscale-policy-apply`. Commit `flake.lock` alongside related changes.
Apply always uses the locked revision, runs policy validation and tests first,
and uses an ETag to reject concurrent changes in the admin console.
To roll back, restore the previous policy in the private repo, publish and lock
that revision, then test and apply it through the same workflow.

Khonsu's access is selected by its Tailscale IPv4 address. SSH checks still
authenticate its owner every 12 hours; the network grants restrict access to
the phone. Its HTTP(S) grant targets osiris's reverse proxy, including QUIC.
These rules govern tailnet traffic; public web-service access remains governed
by the public ingress and application authentication.

### Syncthing node identity

Generate a stable node identity for a host:

```bash
nix shell nixpkgs#syncthing --command syncthing generate --home /tmp/syncthing-config
```

Encrypt the generated `key.pem` and `cert.pem` into that host's secrets file as
`syncthing_key` and `syncthing_cert`.

## Guidance and Resources

- [NixOS.org Manuals](https://nixos.org/learn/)
- [Official Nix Documentation](https://nix.dev)
  - [Best practices](https://nix.dev/guides/best-practices)
- [Noogle](https://noogle.dev/) - Nix API reference documentation.
- [Official NixOS Wiki](https://wiki.nixos.org/)
- [NixOS Package Search](https://search.nixos.org/packages)
- [NixOS Options Search](https://search.nixos.org/options?)
- [Home Manager Option Search](https://home-manager-options.extranix.com/)
- [NixOS & Flakes Book](https://nixos-and-flakes.thiscute.world/) - an excellent
  introductory book by Ryan Yin
