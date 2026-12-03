# modules/hosts

One directory per host. Every `.nix` file in `<h>/` contributes to the same aspect
`flake.modules.nixos.<h>` (an intentional collector), so a host can be split across files.

## Layout of a host dir

- `default.nix`: the host aspect (`imports` of other aspects, hardware, `stateVersion`),
  the inventory entry `nunix.hosts.<h>`, registry entries (`nunix.workstations.<h>`), and
  `flake.nixosConfigurations = config.flake.lib.mkNixos "<system>" "<h>";`.
- `disko-config.nix`: disk layout, a second contributor to `nixos.<h>`.
- `facter.json`: committed nixos-facter report, set with `hardware.facter.reportPath = ./facter.json;`.
  No `hardware-configuration.nix`.
- Extra feature files (`cameras.nix`, `surface.nix`, `udmabuf.nix`) are further contributors.
- `_`-prefixed dirs and files are helpers or data, imported explicitly (`_apps`, `_tv`, `_patches`).

## Adding a host

There is no scaffold recipe: `just new-host` was removed because it referenced a flake template
that never existed.

1. `mkdir modules/hosts/<h>`; write `default.nix` modelled on a similar host
   (`anubis` for a server, `isis` for a laptop, `lindbladian` for a workstation).
   Import `desktop` or `server` plus a boot aspect (`boot` or `boot-limine`), `bare-metal`
   for physical machines, `zfs` if used.
2. Add `nunix.hosts.<h>` (tailscale IPs, `hostKey` for hosts accepting SSH, `userKey`).
   Grep the host name first: a collision merges silently.
3. Set `networking.hostId` (`head --bytes=4 /dev/urandom | od --address-radix=none --format=x4`) for ZFS hosts.
4. Write `disko-config.nix` and generate `facter.json` (`just deploy-new <h>` does it via nixos-anywhere).
5. `git add` the new files (flakes ignore untracked files), then add sops keys in `nunix-secrets`
   and run `nix flake update my-secrets` (see `README.md`).
6. Validate: eval the new host and check the other five drvPaths are unchanged.

## Per-host notes

- `osiris`: homelab server and TV. Imports `(import ./_tv inputs)`, a plain curried module
  (`inputs: { imports = [...]; }`), not an aspect: it needs `inputs`, and it is a data dir, so
  it is not loaded by import-tree. `_tv/README.md` covers the Plasma Bigscreen `tv` account.
  Uses `bluetooth-system` and `kdeconnect` without a Home Manager desktop.
  Registers observability as central (`mkObservability.central`), ingress WireGuard as origin.
- `anubis`: aarch64 OCI edge server (HAProxy, CrowdSec, WireGuard edge). Built on lindbladian via binfmt.
- `lindbladian`: workstation (`nunix.workstations.lindbladian = { }`), build host, Hindsight worker,
  Sunshine, fleet CI. Primary user is `wkrokosz`, not the default.
- `horus`: Legion laptop desktop with `_apps` (autostart) as a sharedModule.
- `isis`: Surface Pro tablet; `tablet-mode`, `_cameras` (see its README), `_iptsd`, `_patches`.
- To swap a desktop host to another DE, replace its `tiling-desktop` import (see `modules/desktop/AGENTS.md`).

## Gotchas

- Do not import an aspect from both a host and a base aspect (`desktop`, `server`, `common`):
  imports are not deduplicated.
- Hosts import aspects as `nixos.<name>` via `let inherit (config.flake.modules) nixos;`.
