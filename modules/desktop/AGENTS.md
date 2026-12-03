# modules/desktop

Aspects for graphical machines (horus, isis, lindbladian) and a few reused by osiris's TV.

## Aspects

- `desktop.nix`: the `nixos.desktop` base. Imports `common`, `builder-client`, bluetooth,
  kdeconnect, dsearch, apps, network-manager, pipewire, plymouth, podman, samba-mounts, theme,
  tlp, voxtype, windows-partition, wine, localsend and more, and pushes the Home Manager
  `shared-desktop` aggregate (`system/hm-shared.nix`) to every user. Add a feature for all
  desktops by importing it here.
- `tiling-desktop/`: Hyprland, DankMaterialShell and the dms greeter.
  `default.nix` pushes `homeManager.tiling-desktop` (`home.nix`, config in `_home/`) to users.
  `hyprland.nix`, `dms.nix`, `greeter.nix` also contribute to `nixos.tiling-desktop`
  (intentional collector).
- `workstation.nix`: `nunix.workstations` registry. A host adds one line
  `nunix.workstations.<h> = { };`; that registers it as a remote builder (`nunix.builders`) and adds
  `cad` and `voxtype-server` to the host aspect. Override builder settings via `.builder`.
- `tablet-mode.nix` + `tablet-plugins.nix` + `_tablet-mode/`: Surface tablet mode (isis only).
  Both files contribute to `nixos.tablet-mode` (intentional collector). See `_tablet-mode/README.md`.
- `bluetooth.nix`: `bluetooth-system` (stack and Blueman only, used by osiris TV), `bluetooth`
  (system plus the shared autoconnect plugin), HM `bluetooth-private` (primary user's device list, in `private-desktop`).
- `localsend.nix`: LocalSend with the firewall opened; imported by `desktop`, so enabled on all desktops.
- Others: `kdeconnect`, `brightness`, `earlyoom`, `extra-users`, `file-manager*`, `keyd`, `logid`, `samba-mounts`,
  `windows-partition`, `theme` (stylix), `tlp`, `plymouth`, `desktop-apps` and `quiet-vt` (HM).

## Swapping the desktop environment

A host picks its DE with one import in `modules/hosts/<h>/default.nix`: `nixos.tiling-desktop`.
To move a host to another DE, add a new aspect (for example `nixos.gnome-desktop` that sets
`home-manager.sharedModules` the way `tiling-desktop/default.nix` does) and replace that import.
Keep DE-specific config out of `desktop.nix`.

## Adding an aspect

Grep for the name, create `desktop/<name>.nix`, and import it from `desktop.nix` (all desktops)
or from one host. Use `home-manager.sharedModules` for Home Manager parts that every user needs.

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

## Gotchas

- `tablet-mode` and `tiling-desktop` are collectors: edit the right file, do not define the same options twice.
- LocalSend, bluetooth and kdeconnect are already in `desktop`; do not import them again from a host
  (osiris imports `bluetooth-system` and `kdeconnect` because it has no `desktop` base).
