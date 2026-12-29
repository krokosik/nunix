# modules/services

Homelab and fleet services. Most run on osiris; some are fleet infrastructure.

## Helper aspects (osiris homelab)

Service modules do not repeat plumbing. They declare entries in shared helper options:

- Traefik routing uses `mkTraefikServices.<name>` with `port`, `host`, `subdomain`, `public`, `chain`,
  `tlsOptions` (a named `tls.options` entry, e.g. for client certificates) and read-only `fullHostname`.
  Every other router gets the `default` options in `traefik/_rules/tls-opts.nix`: TLS 1.3, post-quantum hybrid curves
  and `sniStrict`. `tls12-compat` keeps TLS 1.2 for routes old clients must reach (Jellyfin). Each entry yields a router and service at
  `https://<subdomain>.<publicDomain|privateDomain>`. Middleware chains are in `traefik/_rules/` (helpers, not aspects).
  `mkAllowlistChain` defines IP allowlists.
- Authentik integration uses `mkAuthentik.{oidcApps,forwardAuthApps,launcherApps,extraBlueprints}`.
  See `authentik/AGENTS.md`. OIDC credentials: `just oidc-secrets <app> [host]`.
- The shared native PostgreSQL instance provides `mkPostgresServices.<name>` with `dbName`,
  `consumerService`, `secretName`, `extraCommands`. It provisions the DB, role and a password-rotation oneshot.
  Service-first: each service module owns its DB users, extensions and sops block (e.g. `splitpro:`);
  `postgresql.nix` stays server-level (TCP, authentication, firewall, backup). The package is pinned to a major;
  upgrades are manual (below).
- Shared rootless Podman support provides `mkContainers.enable` and `mkContainerServices.<name>`
  for rootless Podman containers. Prefer a native NixOS module; use containers with justification.
- Shared native Redis uses `mkRedisServices.<name>` from the `redis` aspect.
  Assign each entry a stable, unique `database` number (default native limit: 16 databases).
  `consumerService` lists every consuming unit and defaults to the matching OCI unit.
- The Redis helper grants consumer units socket access, orders them after Redis and
  restarts them with it. Native persistence defaults remain unchanged; tune the instance
  through `services.redis.servers.<instance>`. It exposes `url`, `socketPath`,
  `socketDirectory`, `group` and `serviceUnit`; containers mount the directory read-only and add the group through
  `mkContainerServices.<name>.extraGroups` to retain access inside rootless Podman.
- `mkRedis.instanceName` selects the shared native instance, defaulting to `shared`.
  The Immich aspect supplies a compatibility default of `immich` to preserve its
  existing socket, user and data directory; hosts do not need a compatibility override.
  Logical databases share resources and access permissions; use them for trusted local services.
- Other service aspects cover storage, security, backups, media, finance (`finance-ingest`, `splitpro-sync`) and
  application hosting.
- CrowdSec is one feature, `crowdsec/`: `engine.nix` (aspect `crowdsec`, shared
  engine, firewall bouncer, metrics), `lapi.nix` (`crowdsec-lapi`, the central
  LAPI: PostgreSQL, AppSec WAF and bot challenge, agent and bouncer
  registration) and `agent.nix` (`crowdsec-agent`, hosts reporting to that LAPI).
  Hosts register in the host file, like builders: `nunix.crowdsec.lapi.<h> = { };`
  (exactly one) and `nunix.crowdsec.agents.<h> = { };`. Collectors import the
  matching aspect; the LAPI registers each agent, and agents connect to the LAPI
  host's own `crowdsec` route. No aspect names a host. Proxies add their own log
  sources (`traefik/_rules/bouncer.nix`, `server/ingress/edge-proxy.nix`).

## Observability

Two layers with similar names, do not confuse them:

- `system/observability.nix`, aspect `observability` (in `common`): per-host options `mkObservability` and
  `mkObservabilityServices`, exporters and monitored units.
- `observability/default.nix`, aspect `observability-stack` (central host only, osiris): imports the
  `observability-<part>` aspects (victoriametrics, victorialogs, vmalert, vmagent, alertmanager, grafana,
  power, ingress, rules). Import the stack as one bundle, never its parts individually.

Full docs: `observability/AGENTS.md`. Dashboards: `observability/_dashboards/AGENTS.md`.

## Hindsight (agent memory)

Disabled: no host imports its aspects (osiris and lindbladian keep them commented out, `private-desktop`
keeps the client commented out). Agent memory is now the `agent-memory` and `session-search` aspects in
`modules/apps/ai/`. The module is kept for reference; the database on osiris is not dropped.

`hindsight.nix` has three aspects: `hindsight-server` (database, Traefik route and Authentik app; imported by the
database host, osiris), `hindsight-worker` (the API next to the GPU, lindbladian) and HM `hindsight` (client, in
`private-desktop`). Host roles are constants at the top of the file; an assertion forces `databaseHost` to match the
importing host. The API runs as the `hindsight-worker` aspect in `hindsight.nix`; its server, decision model and
coding-agent packages live in `_hindsight/`. For a new installation, run `just hindsight-secrets`.
Hindsight and the Home Manager Macierz client both use `strata_api_key` from `common/home.yaml`.
The shared file includes lindbladian's system age recipient so Hindsight can load the key at boot.

## Litsearch (paper conversion)

`litsearch.nix` holds `libraryHost` (lindbladian) and the NixOS aspect `litsearch-convert`, imported by that host
only; an assertion forces the importing host to match. The vault syncs through Syncthing, so only one host may run
`lit convert`; every other desktop gets the read-only `litsearch-client` package (OCR, no `convert`) from the HM
aspect `litsearch` (`apps/ai/litsearch.nix`, picked by `osConfig.networking.hostName`), and the library host gets the
full build, so each host has exactly one `lit`. Conversion is `litsearch-convert.service` (oneshot, hardened,
`lit convert --follow`) started by a path unit on `SYSTEM/BIBLIB` only; there is no timer. Path units are
not recursive, so this relies on the flat layout (`SYSTEM/BIBLIB/<key>.pdf`, written by temp file and rename). Every
BibLib export rewrites `bibliography.json`/`refs.bib` there and triggers a cheap no-op run. A trigger while the
service is active is not queued; `--follow` re-scans until nothing changed during a pass and waits for PDFs modified
in the last 30 s. The lock and OCR models live in `~/.cache/{lit,pdf-inspector}`, shared with manual runs.

## Finance ingest (mTFI confirmations into Sure)

`finance-ingest.nix`, aspect `finance-ingest`, books mBank mTFI purchase confirmations as trades in Sure. Its Python
sources and their package (`package.nix`) live outside `modules/`, in the top-level `finance-ingest/`. Proton auto-forwards the bank's e-mails to one
unguessable address at `ingest.<publicDomain>` (`domain`), whose MX names the apex (`hostname`), which resolves to anubis. HAProxy there passes TCP/25 through the
ingress tunnel (`nunix.ingress.origin.<h>.tcpForwards`, PROXY protocol v2) to the receiver's SMTP listener on osiris
(`finance-ingest.service`, port 2525). The receiver requires STARTTLS (TLS 1.3, an ACME certificate through the
Cloudflare DNS challenge), accepts only that address, and processes each message before answering DATA: 250 when
booked, 550/552 to make Proton bounce it, 451 for Proton to retry. Nothing is stored outside Proton and Sure: no
queue, no spool, logs without content or addresses. The receiver holds the Sure API key and checks DKIM, then hands
each PDF to a socket-activated parser (`finance-ingest-parse@`, holds the PESEL, no network). Trade notes carry
`mtfi-*` lines: the document number makes replays no-ops, and unit balances rebuild each register's opening position
and detect missing confirmations.

Setup: create a Sure user and API key with write access to the investment account (`sureAccount`, default `mTFI`)
and run `just finance-ingest-secrets`, or `just finance-ingest-address` when only the address is missing. Both print
the address. In Cloudflare DNS, add `ingest.<publicDomain>` MX 10 `<publicDomain>` (an MX target must have its own
A/AAAA records, never a CNAME); OCI must allow inbound TCP/25 to anubis. Deploy anubis and osiris, add the address as a
Proton forwarding destination, accept the confirmation e-mail, then filter the bank's e-mails to it. After the first
real forward, check the logged DKIM domains against `trustedDkimDomains`. Tests: `finance-ingest/tests` (run by the
package build), with made-up data only, because this repository is public.

## SplitPro sync (shared expenses into Sure)

`splitpro-sync.nix`, aspect `splitpro-sync`, runs `splitpro-sync` from the same package (`splitsync.py`) hourly as a
oneshot with only localhost network. It reads every expense through SplitPro's API and keeps one manual Sure account
per currency (`accountPrefix`: "SplitPro" in PLN, "SplitPro EUR", …) equal to my balance with friends. A friend's
payment books my share there as spending; my payment books the lent part there, excluded, and splits the matching
bank transaction (same amount and currency, within `matchDays`) into my share and an excluded lent part.
Settlements and currency conversions are excluded on both sides. Sure cannot create an excluded transaction, so the
sync splits such an entry into one excluded part. Sure is the only state: entries have the expense id as
`external_id`, and they and the bank transactions carry `ref:splitpro:<id> <fingerprint>` notes lines, so edits and
deletions are mirrored. Payments still without a bank transaction after `unmatchedAfterDays`, or in a currency
without a bank account, get the `splitpro-unmatched` tag. Expenses before `since` add up to one opening balance
entry per currency. Each run compares the accounts with SplitPro's sums and logs `mismatch:` (alert
`SplitProSyncMismatch`); a failed run fails the unit.

Setup: create the "SplitPro" accounts in Sure (manual cash accounts, balance 0) and a SplitPro API key, then run
`just splitpro-sync-secrets`. The sync reuses finance-ingest's Sure API key, so that key's user must be able to
write to the bank and SplitPro accounts.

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

Fleet CI on lindbladian runs `nunix-build-all.timer` on Sundays at 04:00 and
catches up after a missed run. Every run fetches `main` into a separate checkout,
updates all flake inputs except `my-secrets`, and builds every host. The update
commit stays in that checkout. When every host build succeeds, systemd automatically triggers
`nunix-deploy-servers`, which deploys the freshly built revision to anubis and
osiris with deploy-rs rollback. This configured automation is distinct from
authorization to initiate a manual or new deployment; successful builds alone
do not grant that authorization. `lindbladian` is the designated build host for
every flake host, including `anubis` via aarch64 emulation.

## Adding a service

1. Search for the aspect name to avoid collisions, then add the service aspect.
2. Register shared routing, database or Authentik integration as needed. Put
   credentials in `nunix-secrets` and consume them through a service-specific
   sops block.
3. Import the aspect from its owning host only, usually osiris. Prefer a native
   module; justify container use and document secret wiring.
4. If monitoring is appropriate, register it through `mkObservabilityServices`
   (see `observability/AGENTS.md`).


## Gotchas

- Names that are easy to confuse: `observability` (per-host, in `common`) vs `observability-stack` (central); `niks3` (upload client, in `common`) vs `niks3-server` (cache server, osiris).
- Authentik blueprints must be real files (`cp -L`), never `symlinkJoin`; details in `authentik/AGENTS.md`.
- Hindsight (disabled) kept its database in the osiris cluster, covered by the nightly postgresql dumps.

## PostgreSQL major-version upgrades

`services.postgresql.package` is pinned to a specific major in `postgresql.nix` so a rebuild never dumps
and restores the cluster unannounced. Upgrade manually following the
[NixOS manual](https://nixos.org/manual/nixos/stable/#module-services-postgres-upgrading): stop
`postgresql.service`, run `upgrade-pg-cluster` (made available by temporarily setting both packages in a
shell), bump `package = pkgs.postgresql_<new>`, rebuild, and verify before deleting the old data directory.

## Proton Drive backups

`postgresql-backup` writes the cluster dump to its dedicated mount. Proton
backups are currently disabled. To enable them, import `restic-proton` from
`modules/apps/restic.nix` and set the source, repository and schedule in the
host module.

For osiris, back up the PostgreSQL dump and Immich's `library`, `upload`, and
`profile` directories together. Require both datasets to be mounted. Immich
can regenerate thumbnails and encoded videos after a restore.

On a trusted desktop, create a `[proton]` remote of type `protondrive` in a
private temporary rclone config. Use the current six-digit code at login if the
account uses TOTP. List `proton:` once to make rclone save the session. Keep
`type`, `username`, `client_uid`, `client_access_token`, `client_refresh_token`,
and `client_salted_key_pass` in the copy for the server. Keep the password,
mailbox password, and TOTP seed out of that copy. Initialize Proton Drive in a
browser first if the account has never used it.

Store the session-only config as `restic_proton_rclone_config` in the host's
SOPS `secrets.yaml` and declare `sops.secrets.restic_proton_rclone_config = { };`
in the host module. The service copies it into a root-only state directory when
it changes. Rclone keeps refreshed session tokens there. To keep the Proton
session out of SOPS entirely, install the same config as root at
`/var/lib/restic-proton/rclone.conf` with directory mode `0700` and file mode
`0600`, and omit the SOPS declaration. If Proton invalidates the session and
rclone cannot refresh it, repeat the desktop login and replace the session.

Use `run0 restic-proton snapshots` to verify the first scheduled backup and
restore a dump to a temporary directory before relying on the repository.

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
