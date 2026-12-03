# modules/services

Homelab and fleet services. Most run on osiris; some are fleet infrastructure.

## Helper aspects (osiris homelab)

Service modules do not repeat plumbing. They declare entries in shared helper options:

- `traefik/traefik.nix` (`traefik`): `mkTraefikServices.<name>` with `port`, `host`, `subdomain`, `public`, `chain`
  and read-only `fullHostname`. Each entry yields a router and service at
  `https://<subdomain>.<publicDomain|privateDomain>`. Middleware chains are in `traefik/_rules/` (helpers, not aspects).
  `mkAllowlistChain` defines IP allowlists.
- `authentik/` (`authentik`, `authentik-flows`, `authentik-google`): `mkAuthentik.{oidcApps,forwardAuthApps,launcherApps,extraBlueprints}`.
  See `authentik/AGENTS.md`. OIDC credentials: `just oidc-secrets <app> [host]`.
- `postgresql.nix` (`postgresql`): shared native instance. `mkPostgresServices.<name>` with `dbName`,
  `consumerService`, `secretName`, `extraCommands`. It provisions the DB, role and a password-rotation oneshot.
  Service-first: each service module owns its DB users, extensions and sops block (e.g. `splitpro:`);
  `postgresql.nix` stays server-level (TCP, authentication, firewall, backup). The package is pinned to a major;
  upgrades are manual (below).
- `system/oci-containers.nix` (`oci-containers`, in `common`): `mkContainers.enable` and `mkContainerServices.<name>`
  for rootless Podman containers. Prefer a native NixOS module; use containers with justification.
- `garage.nix` (`mkGarageBucket`), `crowdsec.nix`, `nfs.nix`, `storage-backups.nix`, `geoipupdate.nix`, `ip2location.nix`.
- Reference implementation of a new service: `splitpro.nix` (Postgres, Traefik, OIDC via `mkAuthentik.oidcApps.splitpro`).
- `homepage.nix`: minimal site for Google's OAuth requirements. Its static pages are the homepage service's own data
  and live next to its module.
- Other services (one aspect per file): actualbudget, bentopdf, convertx, immich, livesync, nixflix, psitransfer,
  splitpro, niks3 (`niks3-server`, the binary cache; the upload client is `system/niks3.nix`), dsearch, sunshine.
- `anubis/` (`anubis-crowdsec`, `anubis-haproxy`): edge-server aspects, not related to the Anubis proxy product.

## Observability

Two layers with similar names, do not confuse them:

- `system/observability.nix`, aspect `observability` (in `common`): per-host options `mkObservability` and
  `mkObservabilityServices`, exporters and monitored units.
- `observability/default.nix`, aspect `observability-stack` (central host only, osiris): imports the
  `observability-<part>` aspects (victoriametrics, victorialogs, vmalert, vmagent, alertmanager, grafana,
  power, ingress, rules). Import the stack as one bundle, never its parts individually.

Full docs: `observability/AGENTS.md`. Dashboards: `observability/_dashboards/AGENTS.md`.

## Hindsight (agent memory)

`hindsight.nix` has three aspects: `hindsight-server` (database, Traefik route and Authentik app; imported by the
database host, osiris), `hindsight-worker` (the API next to the GPU, lindbladian) and HM `hindsight` (client, in
`private-desktop`). Host roles are constants at the top of the file; an assertion forces `databaseHost` to match the
importing host. Secrets: `just hindsight-secrets`.

## Builder registry, client and cache

`builder.nix` defines `nunix.builders.<h>` (port, systems, trustedClients) and aspects:
`builder` (daemon, added automatically to registered hosts through a collector), `builder-client` (desktops, in `desktop`)
and `builder-cache` (servers, in `server`). Do not import `builder` yourself; register the host
(`nunix.workstations.<h> = { }` registers it too). The daemon runs `nix-grpc-daemon` with mTLS on the host's Tailscale address.
Desktops in `trustedClients` send builds to it, still build `preferLocalBuild` derivations locally, and build
everything locally while the daemon is unreachable. Servers only download store paths, using one shared read-only
certificate. Public certificates live in `nunix-secrets/nix-grpc-store/`; issue them with `just grpc-store-init`
and `just grpc-store-cert <host>`.

## Fleet CI

`fleet-ci.nix` (lindbladian): `nunix-build-all.timer` fetches `main` into a separate checkout daily at 04:00
and builds every host, keeping successful outputs, then triggers `nunix-deploy-servers`. `lindbladian` is the
designated build host for all flake hosts, including `anubis` via aarch64 emulation. Run full builds there; builds do not
authorize deployment.

## Adding a service

1. Grep the aspect name. Create `services/<name>.nix` with `flake.modules.nixos.<name>`.
2. Register it in `mkTraefikServices`, `mkPostgresServices`, `mkAuthentik.*` as needed. Add secrets to
   `nunix-secrets` and a service-specific sops block.
3. Import it from the owning host only (usually osiris). Explain the native-module approach and note secret wiring.
4. If it should be monitored, add `mkObservabilityServices.<name>` (see `observability/AGENTS.md`).

## Unused

`firefly-iii.nix` is defined but not imported by any host (see `modules/system/AGENTS.md`).

## Gotchas

- Names that are easy to confuse: `observability` (per-host, in `common`) vs `observability-stack` (central); `niks3` (upload client, in `common`) vs `niks3-server` (cache server, osiris).
- Authentik blueprints must be real files (`cp -L`), never `symlinkJoin`; details in `authentik/AGENTS.md`.
- Hindsight database lives in the osiris cluster so it is covered by the nightly postgresql dumps.

## PostgreSQL major-version upgrades

`services.postgresql.package` is pinned to a specific major in `postgresql.nix` so a rebuild never dumps
and restores the cluster unannounced. Upgrade manually following the
[NixOS manual](https://nixos.org/manual/nixos/stable/#module-services-postgres-upgrading): stop
`postgresql.service`, run `upgrade-pg-cluster` (made available by temporarily setting both packages in a
shell), bump `package = pkgs.postgresql_<new>`, rebuild, and verify before deleting the old data directory.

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
