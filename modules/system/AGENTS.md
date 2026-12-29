# modules/system

Base aspects shared by many hosts. Every host gets `common` through `desktop` or `server`.

## Aspects

- `common.nix`: the `nixos.common` aggregate of base system aspects
- `fleet.nix`: `nunix.hosts` inventory option (flake-level) and the `nixos.fleet` aspect that
  exposes `config.nunix.hosts` and `config.nunix.self` read-only. Set values only in a host's
  `nunix.hosts.<h>` entry. `mkNixos` adds `fleet` itself, so never import it.
- `constants.nix`: `generic.constants` (`config.constants.*`), usable in NixOS and Home Manager.
  `mkNixos` adds it to both classes.
- `home-manager.nix`: `nixos.home-manager` wiring: global pkgs, `sharedModules` (sops, `shared-common`),
  and the primary user declared as an empty user so shared modules reach it.
- `hm-shared.nix`: Home Manager aggregates. `shared-common` (all users on all hosts),
  `shared-desktop` (pushed by the `desktop` aspect to all desktop users), `private-desktop`
  (primary user on desktops: imports `private-common` plus `agent-hub-client`, beeper, browse, gh, restic, ...).
- `private-common.nix`: primary user on every host: `home-base`, `git`, `agent-skill-packages`, `slop`, `mcp`,
  `agent-memory`, `session-search`, `herdr`.
  This is how `agent-skills` and `agent-hooks` reach the user (see `modules/apps/ai/AGENTS.md`).
- Home Manager basics cover shared home setup, XDG paths and narrowly scoped decluttering.
- Hardware and boot aspects include `bare-metal`, `boot`, `boot-limine`, `zfs`, `intel-gpu`, `btop-intel-gpu`, `hibernation`, `disko` and `media-share`.
- Policy and shared service aspects include `users`, `sops`, `ssh`, `firewall`, `nix`, `run0`, `tailscale`, `observability`, `oci-containers` and `niks3`.
- `nix-build-credentials` supplies the private flake fetch credentials to desktops. The shared `ssh` aspect handles fleet host pins and SSH aliases.
- Desktops import `dev` and `comma`. Desktops and the `tv` aspect import `avahi` for local discovery.
- Host composition selects the aspects that apply to each host.
- Per-host monitoring options are documented in `modules/services/observability/AGENTS.md`.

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

`home-declutter.nix` is only for home-directory clutter fixes for applications
that do not have their own aspect in this configuration. When an app aspect
exists, implement its XDG paths and environment in that aspect instead. The
`HOME-CLUTTER.md` log records each attempt by path, including findings, tests,
rollback and next steps. The `home-gardener` agent maintains it: read the
relevant entry before researching, record results, and do not repeat failed
attempts without new evidence. Profile applications for XDG compliance and
verify the resulting paths before choosing a mitigation.

## Gotchas

- Home Manager aspects are pushed through `home-manager.sharedModules` (all users) or
  `home-manager.users.<user>.imports` (primary user). Importing the same HM aspect through both paths duplicates it.
- Secrets: system secrets via sops-nix; Home Manager reads its age key from a system secret.
  Per-host files live in `nunix-secrets/<host>/`, shared in `common/` and `server/`.
- Users: `mutableUsers = false`; password hash from sops `login_password_hash` with `neededForUsers`.
