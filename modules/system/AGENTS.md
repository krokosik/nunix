# modules/system

Base aspects shared by many hosts. Every host gets `common` through `desktop` or `server`.

## Aspects

- `common.nix`: the `nixos.common` aggregate: observability, oci-containers, niks3, tz-locale,
  timesyncd, smartmon, run0, resolved, packages, dev, env, comma, avahi, firewall, sops, ssh,
  users, nix, home-manager. Add a universal feature by importing it here, once.
- `fleet.nix`: `nunix.hosts` inventory option (flake-level) and the `nixos.fleet` aspect that
  exposes `config.nunix.hosts` and `config.nunix.self` read-only. Set values only in a host's
  `nunix.hosts.<h>` entry. `mkNixos` adds `fleet` itself, so never import it.
- `constants.nix`: `generic.constants` (`config.constants.*`), usable in NixOS and Home Manager.
  `mkNixos` adds it to both classes.
- `home-manager.nix`: `nixos.home-manager` wiring: global pkgs, `sharedModules` (sops, `shared-common`),
  and the primary user declared as an empty user so shared modules reach it.
- `hm-shared.nix`: Home Manager aggregates. `shared-common` (all users on all hosts),
  `shared-desktop` (pushed by the `desktop` aspect to all desktop users), `private-desktop`
  (primary user on desktops: imports `private-common` plus beeper, browse, gh, hindsight, restic, ...).
- `private-common.nix`: primary user on every host: `home-base`, `git`, `agent-skill-packages`, `slop`, `mcp`.
  This is how `agent-skills` and `agent-hooks` reach the user (see `modules/apps/ai/AGENTS.md`).
- `home-base.nix`, `home-manager-base.nix`, `xdg.nix`, `home-declutter.nix`: Home Manager basics.
- Hardware and boot: `bare-metal` (fwupd etc.), `boot`, `boot-limine`, `zfs`, `intel-gpu`, `btop-intel-gpu`,
  `hibernation`, `disko` (module only), `media-share` (NFS client for the LAN library).
- Policy and services: `users` (`extraUsers` option), `sops`, `ssh`, `firewall`, `nix`, `run0`, `tailscale`,
  `observability` (per-host monitoring options, see `modules/services/observability/AGENTS.md`),
  `oci-containers` (`mkContainers`, `mkContainerServices`), `niks3` (upload client).

## Adding an aspect

1. `grep -rn "modules\.nixos\.<name>\b" modules` to avoid a collision.
2. New file `system/<name>.nix` with `flake.modules.nixos.<name> = { ... };`.
3. Import it from exactly one place: `common` (all hosts), `desktop`/`server`, or a host.

## Available but unused aspects

Defined, evaluated nowhere. Import them from a host when needed; verified with grep, no references:

- `nvidia-gpu` (`system/nvidia-gpu.nix`): NVIDIA-only Wayland laptop profile (KMS in initrd). lindbladian and horus configure nvidia inline.
- `power` (`system/power.nix`): powertop, TLP and a (disabled) battery charge limit unit.
- `sysctl` (`system/sysctl.nix`): raises inotify watchers.
- `systemd` (`system/systemd.nix`): faster shutdown timeouts, higher fd limits.
- `disable-deep-sleep` (`system/disable-deep-sleep.nix`): caps C-states.
- `firefly-iii` (`modules/services/firefly-iii.nix`): service, not enabled on any host.

## Home directory declutter (`home-declutter`)

`home-declutter.nix` keeps `$HOME` clean via XDG paths, env variables and wrappers
(PSQL history, wget HSTS, nvidia settings, AWS, ...). `HOME-CLUTTER.md` in this directory is the
log of every attempted fix per path (findings, tests, rollback, next step). The `home-gardener`
agent (`.opencode/agents/home-gardener.md`) maintains it: read the target's entry before
researching, record results, and do not repeat failed attempts without new evidence.

## Gotchas

- Home Manager aspects are pushed through `home-manager.sharedModules` (all users) or
  `home-manager.users.<user>.imports` (primary user). Importing the same HM aspect through both paths duplicates it.
- Secrets: system secrets via sops-nix; Home Manager reads its age key from a system secret.
  Per-host files live in `nunix-secrets/<host>/`, shared in `common/` and `server/`.
- Users: `mutableUsers = false`; password hash from sops `login_password_hash` with `neededForUsers`.
