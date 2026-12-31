# modules/desktop

Aspects for graphical machines (horus, isis, lindbladian) and a few reused by osiris's TV.

## Composition

- The `nixos.desktop` base imports common graphical features and distributes
  `shared-desktop` to all desktop users. Add a feature for all desktops there.
- `tiling-desktop` combines the desktop environment's NixOS and Home Manager
  configuration as an intentional collector.
- The workstation registry uses `nunix.workstations`. A host adds
  `nunix.workstations.<h> = { };` to register as a remote builder (`nunix.builders`)
  and add `voxtype-server` to its aspect. CAD applications are selected explicitly in host imports. Override builder settings via `.builder`.
- Tablet mode is an intentional collector used on isis; its implementation notes
  are in `_tablet-mode/README.md`.
- Bluetooth exposes system, desktop and primary-user pieces. The system-only
  variant is used by osiris TV; desktop features are imported by the desktop base.

## Swapping the desktop environment

A host picks its DE with one import in `hosts/<h>/default.nix`: `nixos.tiling-desktop`.
To move a host to another DE, add a new aspect (for example `nixos.gnome-desktop` that sets
`home-manager.sharedModules` the way `tiling-desktop/default.nix` does) and replace that import.
Keep DE-specific config out of `desktop.nix`.

## Adding a feature

Search for the aspect name to avoid collisions, define it in the desktop area,
and import it from the desktop base or one host. Use
`home-manager.sharedModules` for Home Manager parts every user needs.

## Desktop Samba shares

All desktops automount `//qotex.qot.internal/data` and `//qotex.qot.internal/assets` at `/mnt/data` and
`/mnt/assets`. Only the primary user gets `~/data` and `~/assets` symlinks, and local read/write access is
restricted to that user. lindbladian sets `desktop.sambaMounts.allUsers = true` for every normal user.
All local users share one Samba identity.

Add this system secret to each desktop's `secrets.yaml` in `nunix-secrets` (sops), then commit,
push and run `nix flake update my-secrets`:

```yaml
samba:
  credentials: |
    username=YOUR_SAMBA_USERNAME
    password=YOUR_SAMBA_PASSWORD
    domain=YOUR_DOMAIN
```

Omit `domain` if not needed. Mounts are triggered by access, time out after 10 seconds and release after two idle
minutes; boot never waits for them. Connect the VPN (DNS and routing for `qot.internal`) first.

## Dictation (VoxType)

`apps/voxtype.nix` provides the client on desktops. A host with `nunix.voxtype.server` (workstations via
`voxtype-server`) runs Whisper `large-v3-turbo` on its GPU, listening on its Tailscale address,
port 18080. Clients run two user services, `voxtype` (local) and `voxtype-remote`, which conflict with
each other; a probe starts the remote one while the server is healthy and the local one otherwise.
The tailnet encrypts the connection and no API secret is needed.

## Dux Calendar (dcal)

`nixos.dcal` (all desktops) installs the app and starts `dcal.service` with the graphical session.
Importing `homeManager.dcal-export` activates the periodic export (`services.dcal-export.*`) that
writes upcoming events to `outputFile` as JSON; only lindbladian imports it. The timer is `WantedBy` and `PartOf` `dcal.service`, so it starts and stops with the daemon.
The export service uses `Requisite=` on the daemon, so a run fails when the daemon is down instead of starting it.
Retries come from `Restart=on-failure` on the oneshot, not from the script.

## Gotchas

- `tablet-mode` and `tiling-desktop` are collectors: edit the right file, do not define the same options twice.
- LocalSend, bluetooth and kdeconnect are already in `desktop`; do not import them again from a host
  (osiris imports `bluetooth-system` and `kdeconnect` because it has no `desktop` base).
