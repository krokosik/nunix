### Hosts

To add a host:

1. Add it to `flake.nix` (`mkSystem`).
<!-- 2. Set its wireguard address in the host's `configuration.nix` -->
   <!-- (`networks."wg0".address`). -->
<!-- 3. Add its LAN IPs to `networking.hosts` in -->
   <!-- `hosts/modules/desktops/networking.nix`. -->
2. Add sops keys (see the install/post-install sections below).
3. Install per [General Install Procedures](#general-install-procedures).

## General Install Procedures

### Tips

1. Generate hostId (for ZFS systems): `head -c4 /dev/urandom | od -A none -t x4`
2. Hetzner VMs apparently require grub instead of systemd-boot (as of 2025-08)
3. Available options:
    a. isVirtual (bool) - set for virtual hardware (VPS or VM). Default false.
    b. latestZFSKernel (bool) - set to use latest available ZFS compatible kernel. Default false.
    c. user - set `user` in its `nunix.hosts` entry (`modules/_legacy/modules/common/hosts.nix`) to override the default krokosik.
    d. role (desktop|server|shared) - set host role. Shared means a workstation that is also used by others. Default server.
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
   (if needed) in modules/hosts/<host>/disko-config.nix.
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
        
### Desktop Samba shares

All desktops automount `//qotex.qot.internal/data` and
`//qotex.qot.internal/assets` at `/mnt/data` and `/mnt/assets`. Only the primary
user gets `~/data` and `~/assets` symlinks. Local read/write access is restricted
to that user by default; `lindbladian` sets `desktop.sambaMounts.allUsers = true`
to allow every normal user (members of the `users` group) access through `/mnt`.
All local users accessing a share use the same Samba identity.

Add this **system secret** to `horus/secrets.yaml`, `isis/secrets.yaml`, and
`lindbladian/secrets.yaml` in `nunix-secrets`, using SOPS:

```yaml
samba:
  credentials: |
    username=YOUR_SAMBA_USERNAME
    password=YOUR_SAMBA_PASSWORD
    domain=YOUR_DOMAIN
```

Omit `domain` if it is not needed. The credential file is decrypted as root-only
`/run/secrets/samba_credentials`; it is not a Home Manager secret. Commit and
push the secrets changes, then run `nix flake update my-secrets` here before
deploying so the locked secrets input includes the new key.

Mounts are triggered by directory access, with a 10-second mount timeout, and
released after two idle minutes. On `isis` and `horus`, first connect the VPN
(including DNS/routing for `qot.internal`), then open either directory. If an
offline access fails, connect the VPN and try again. Boot does not depend on
the shares being reachable. Disconnecting the VPN while files are in use can
still interrupt or stall I/O; close files before disconnecting.

### Tailscale addresses

Machine addresses live in `modules/_legacy/modules/common/tailscale-addresses.nix`. NixOS
modules use `config.tailscaleAddresses.<machine>.ipv4` or `.ipv6`; Home Manager
modules use `osConfig.tailscaleAddresses.<machine>.ipv4` or `.ipv6`. This shared
inventory also supplies ingress rules and Grafana device labels.

### Surface dictation

Isis uses VoxType's CLI backend with a per-recording remote-first wrapper.
Lindbladian keeps Whisper `large-v3-turbo` loaded on its GPU and listens only
on its Tailscale IPv4 address, port 18080. The service permits only Isis's
Tailscale IPv4 address through systemd's IP filter. No API secret is required;
Tailscale encrypts and authenticates the connection. Update
`modules/_legacy/modules/common/tailscale-addresses.nix` if either machine's address changes.

If the remote connection fails (2-second connection timeout), the response is
invalid, or the request exceeds 30 seconds, the same recording is transcribed
locally with Vulkan and `medium`. The next recording tries Lindbladian again.
Both paths detect the language automatically for English and Polish. The
remote path concatenates structured segments without adding separators, so
words split across segment boundaries keep their original spaces.
The local CLI loads the model for each fallback recording, so offline processing remains
slow. Hotkeys, OSD, and text insertion still belong to VoxType.

Deploy Lindbladian first, then Isis. To verify fallback, dictate once with
Lindbladian's `whisper-server.service` running, once with it stopped, and once
after restarting it. Inspect the server journal and Isis's user VoxType journal
to confirm the chosen path. Wrapper tests run with `bash tests/voxtype-fallback.sh`.

### PostgreSQL major-version upgrades

`services.postgresql.package` is pinned to a specific major
(`postgresql_17` at time of writing) in `modules/_legacy/hosts/osiris/services/postgresql.nix` so
that a rebuild never dumps and restores the cluster without warning. Major
upgrades are a manual operation, following the canonical NixOS recipe:

- [NixOS manual — Upgrading PostgreSQL](https://nixos.org/manual/nixos/stable/#module-services-postgres-upgrading)

The short version: stop `postgresql.service`, run the
`upgrade-pg-cluster` script (made available by temporarily setting both the
old and new packages in a shell), bump `package = pkgs.postgresql_<new>` in
this repo, rebuild, and verify before deleting the old data directory.

# Services

To avoid Nix bloat and having to repeat the same service configuration across multiple services,
helper options should exist in `modules/_legacy/modules/common/oci-containers.nix` and shared services like Postgres, Traefik
or Authentik. If the helper options are insufficient for a service, it should be expanded to cover
the additional use case. A reference implementation is in `modules/_legacy/hosts/osiris/services/splitpro.nix` which
connects to Postgres in `modules/_legacy/hosts/osiris/services/postgresql.nix`, Traefik in `modules/_legacy/hosts/osiris/services/traefik.nix`,
and uses the helper options in `modules/_legacy/modules/common/oci-containers.nix`. SplitPro also
registers its OIDC provider via `mkAuthentik.oidcApps.splitpro`.

## Authentik (SSO)

`modules/_legacy/hosts/osiris/services/authentik.nix` deploys Authentik as native systemd units via
the [`nix-community/authentik-nix`](https://github.com/nix-community/authentik-nix)
flake input — *not* containers. The module's `services.authentik` runs three
units (`authentik`, `authentik-worker`, `authentik-migrate`) under
`DynamicUser=true`, talks to the shared postgres over the unix socket via
peer auth (so no role password is needed). Traefik fronts it
at `authentik.${config.publicDomain}`.

### Declarative configuration via blueprints

Groups, applications, OAuth/proxy providers, and group bindings are
managed as Authentik **blueprints** (YAML, applied idempotently by the
worker on startup and periodically). The factory generates the OIDC and
forward-auth app blueprints from Nix declarations; other blueprint
directories can be contributed via `mkAuthentik.extraBlueprints`.

The module merges its blueprints with the upstream-bundled set into a
single `blueprints_dir` via `pkgs.runCommandLocal` + `cp -rL`. **Do not
use `pkgs.symlinkJoin`** here: authentik's `retrieve_file` calls
`Path(...).resolve()` and rejects anything that resolves outside
`blueprints_dir`, so symlink-joined entries (which dereference back to
their original store paths) all fail with "Invalid blueprint path".
Real files via `cp -L` are required.

### Adding a launcher to Authentik

Use `mkAuthentik.launcherApps` for dashboard links to services that handle their
own login:

```nix
mkAuthentik.launcherApps.seerr = {
  displayName = "Seerr";
  displayGroup = "Apps";
  accessGroup = "family";
  launchUrl = config.mkTraefikServices.seerr.fullHostname;
};
```

Each entry generates an application that has no provider, plus a group binding
that controls tile visibility. It does not protect access to the destination.
No credentials, OIDC provider, or forward-auth configuration are created.
The default access group is `admins`, and the default display group is
`Infrastructure`. `host`, `launchUrl`, `slug`, `displayName`, and `iconUrl`
can be overridden; the default launch URL is `https://<name>.<publicDomain>`.

### Adding an OIDC service to Authentik

1. From this repo, run `just oidc-secrets <app> [host]` (default host:
   `osiris`). The recipe generates random client credentials under
    `<app>/oidc_client_id` and `<app>/oidc_client_secret` in
    `../nunix-secrets/<host>/secrets.yaml`, stages and commits only that
    file in the secrets repo, pushes, then runs
    `nix flake update my-secrets` here.
   It requires a clean secrets checkout on `main` synced with `origin/main`
   and refuses to overwrite existing or partial credentials. It never
   prints their values. If the push fails, the lockfile is not updated;
   resolve the push before updating the lockfile.
2. Register `mkAuthentik.oidcApps.<app>` in the application's module.
   Supply `redirectUris` (strictly matched callback URLs) and choose
   `accessGroup` and `displayGroup` as needed. Optional Authentik
   properties include `displayName`, `providerName` (default
   `provider for <app>`), `slug`, `host`, `launchUrl`, `iconUrl`, and
    `logoutUri` and `logoutMethod`. For Authentik back-channel logout,
    set `logoutMethod = "backchannel"` alongside the app's back-channel
    `logoutUri` (as in Immich). The computed `issuerUrl` defaults to the Authentik
    Traefik URL plus `/application/o/<slug>/` (including the trailing
    slash required to match Authentik's discovery `issuer`).
3. Deliver the credentials in the *app* module using the exposed
   `credentials.clientId.secretName` and
   `credentials.clientSecret.secretName`. SplitPro, for instance, maps
   these to `AUTHENTIK_ID` and `AUTHENTIK_SECRET` in its own
   `sops.templates."splitpro.env"`, and assigns `oidc.issuerUrl` to
   `AUTHENTIK_ISSUER`. Consumer env files, restarts, and startup ordering
   belong to the consuming service. Set its Traefik chain to
   `chain-no-auth` so the app can handle OIDC itself.
4. Review and commit `flake.lock` alongside the Nix changes and run
   `nix flake check` before deployment. A missing key at deployment
   usually means the pinned secrets revision is stale.

The factory registers the sops credentials, generates an Authentik OAuth2
provider, application and access-policy binding, and passes the values to
the blueprint importer using `!Env`. It does **not** generate random values
during Nix evaluation or configure the app's credential delivery. The
default sops secret names and source keys are `<app>/oidc_client_id` and
`<app>/oidc_client_secret`. Override `credentials.<kind>.key` only when
adopting differently named existing keys; `owner`, `group`, and `mode`
default to `root`, `root`, and `0400` for the decrypted files.

For a public/PKCE client, set `publicClient = true`: the factory reads only
the client ID and never provisions or references a client secret. The
`oidc-secrets` recipe currently generates *both* values, including an
unused secret for public clients.

**The generated blueprint sets `grant_types` explicitly.** authentik 2026.x added
`OAuth2Provider.grant_types` (defaults to an empty list) and the
authorize view now rejects any flow whose grant isn't listed
(`Invalid grant_type for provider` → the app gets a malformed-request
error and sends the user back to its login page). Providers created under an
older authentik were back-filled by the migration, so the omission is
invisible until a provider is created **fresh** on 2026.x — a new app,
a new host, or a `recovery:all` / `bootstrap:reinstall` rebuild (which
recreates every provider at once and would otherwise break all SSO
simultaneously). `[authorization_code, refresh_token]` is authentik's
own UI default and the right value for every app here, including
`public`/PKCE clients.

Reference: [model fields](https://docs.goauthentik.io/customize/blueprints/v1/models),
[YAML tags](https://docs.goauthentik.io/customize/blueprints/v1/tags).

### Forward-auth via Traefik

For services that don't speak OIDC themselves, gate them via Authentik's embedded outpost +
Traefik's `forward_auth`. Register the app via
`mkAuthentik.forwardAuthApps.<name>` — the aggregator emits the
proxy provider + application + policy binding into a single merged
blueprint per host (so two forward-auth apps don't clobber the
embedded outpost's global `providers` list). The app's Traefik router
uses `chain-authentik` to require that provider's access group.

qBittorrent registers under `qbit` to match its Traefik subdomain;
the existing WebUI password still applies after Authentik lets an
admin through. KWS is the hidden `forward_domain` fallback for hosts
without a dedicated provider: its authentication URL is Authentik's
public hostname and its cookie domain is `config.publicDomain`.
Its own access binding is restricted to `admins`; keep apps with
different access rules on separate `forward_single` providers.

OIDC apps use the `chain-no-auth` middleware instead, which skips the forward-auth check and
lets the app talk to Authentik directly.

## Observability

See [OBSERVABILITY.md](OBSERVABILITY.md) for the stack architecture, service
registration, host and storage alerts, secrets, and runtime checks.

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

## LAN media library

Isis and horus automount `192.168.1.17:/` at `/mnt/media`. Only `movies`
and `tv` are exported, through a separate bind-mounted NFSv4 tree on osiris.
Downloads and images are excluded. The whole `192.168.1.0/24` subnet has
read/write access using client-supplied UIDs; root is squashed. Your UID 1000
uses osiris's server-side `media` group membership. No secrets are required.

After deploying osiris, explicitly repair existing library ACLs once:
`run0 systemctl start media-library-permissions.service`. This preserves
ownership and adds media group access and default directory ACLs. Hard-linked
files also receive the ACL through their shared inode. The scan never runs at
boot; repeat it explicitly if imported files have restrictive permissions.

Deploy the clients after the server. Close applications using the old mount,
then run `run0 systemctl stop mnt-media.mount` and
`run0 systemctl restart mnt-media.automount` on each client. Opening
`/mnt/media` triggers mounting. Check create, edit, rename and delete operations
with temporary files in both library directories as your normal user, and
confirm downloads and images are absent. Check service playback on osiris too.

For failures, inspect `journalctl --unit=mnt-media.mount` on the client and
`journalctl --unit=nfs-server` on osiris. Boot does not require the server;
initial mounting times out after 15 seconds and idle mounts expire after ten
minutes. Active hard-mounted operations can wait during a server outage and
resume when it returns. Do not force-unmount during writes.
