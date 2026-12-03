# Authentik (SSO)

Files: `authentik.nix` (server, factory options `mkAuthentik.*`), `flows.nix`, `google.nix`
(`mkAuthentik.google.enable`), `_blueprints/` (static YAML). Aspects: `authentik`, `authentik-flows`, `authentik-google`.


`modules/services/authentik/authentik.nix` deploys Authentik as native systemd units via
the [`nix-community/authentik-nix`](https://github.com/nix-community/authentik-nix)
flake input — *not* containers. The module's `services.authentik` runs three
units (`authentik`, `authentik-worker`, `authentik-migrate`) under
`DynamicUser=true`, talks to the shared postgres over the unix socket via
peer auth (so no role password is needed). Traefik fronts it
at `authentik.${config.constants.publicDomain}`.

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
public hostname and its cookie domain is `config.constants.publicDomain`.
Its own access binding is restricted to `admins`; keep apps with
different access rules on separate `forward_single` providers.

OIDC apps use the `chain-no-auth` middleware instead, which skips the forward-auth check and
lets the app talk to Authentik directly.

