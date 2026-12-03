# AGENTS.md

NixOS flake for the nunix fleet (`osiris`, `anubis`, `lindbladian`, `horus`, `isis`)
in the dendritic pattern: flake-parts plus import-tree. Install and secrets
procedures are in `README.md`. Area-specific context lives in per-folder
`AGENTS.md` files; read the one for the folder you are changing.

## Working here

- The user is new to NixOS but an experienced sysadmin. Back design choices with
  a brief rationale and propose alternatives. Ask before non-trivial system changes.
- Security first: firewall on, role-gated services, immutable users, least privilege.
- Builds happen on `lindbladian` (see `modules/services/AGENTS.md`). A build never authorizes a deploy.
- Services from the old Docker compose stack on osiris migrate incrementally.
  Prefer a native NixOS module, fall back to `virtualisation.oci-containers`
  with justification, and ask first. Each service owns its DB users and sops block.
- Never `find /nix/store`. Use only nix3 commands. Prefer `jq` over python. Bundle
  `nix eval` probes into one call returning one JSON object. Missing binary: `, <cmd>`.
- Secrets are a separate private repo (`my-secrets` input, `~/work/nunix-secrets`).
  After changing it run `nix flake update my-secrets` and commit `flake.lock`.
- Hardware comes from nixos-facter (`hardware.facter.reportPath = ./facter.json`).

## Repo map

- `flake.nix`: inputs; outputs are `flake-parts.mkFlake` over `import-tree ./modules`.
- `modules/nix/`: flake-parts setup, `mkNixos`, deploy-rs, rescue ISO, devShell, formatter.
- `modules/hosts/<h>/`: one dir per host (aspect `nixos.<h>`, inventory entry, disko, facter).
- `modules/system/`: base aspects every host gets (common, users, sops, nix, fleet, constants, Home Manager wiring).
- `modules/desktop/`: desktop base, tiling desktop, tablet mode, workstation registry.
- `modules/server/`: server base, sshd, tailscale, ingress WireGuard.
- `modules/services/`: homelab services, observability, builder registry, CI, hindsight.
- `modules/apps/`: per-app aspects (mostly Home Manager); `apps/ai/` is agent tooling.
- `ai/`: personal skills (`skills/`), shared agent context, skill packaging.
- `dotfiles/`: raw config trees (nvim). `wallpapers/`: images. `lib/types/`: shared option types.
- `docs/`: static data only (homepage service's OAuth pages, moving next to its module). `scripts/`: uv scripts. `tests/`: shell tests.

## Dendritic rules

- Every non-`_` `.nix` file under `modules/` is a flake-parts module, loaded by import-tree.
  Files and dirs starting with `_` are skipped: use them for helpers and data
  (`_deploy.nix`, `_tv/`, `_blueprints/`) and import them explicitly.
- Features are aspects: `flake.modules.<class>.<name>` with class `nixos`,
  `homeManager` or `generic` (readable from both, e.g. `constants`).
- Collectors: the same `<class>.<name>` in several files merges. Do this only on
  purpose: host dirs (`nixos.<host>`), `tiling-desktop` and `tablet-mode`, and
  registry-generated aspects. ALWAYS `grep -rn "modules\.nixos\.<name>\b" modules` before naming
  an aspect: an accidental collision merges silently.
- Import each aspect along exactly one path. Aspect imports are not deduplicated,
  so importing twice duplicates its options and config (list merges, conflicts).
- Take `inputs` and `config` from the outer flake-parts function:
  `{ inputs, config, ... }: { flake.modules.nixos.x = { ... }: { ... }; }`. There are no
  `specialArgs`. Reference other aspects as `config.flake.modules.<class>.<name>`.

## How a host composes aspects

`modules/hosts/<h>/default.nix` defines `flake.modules.nixos.<h>`, whose `imports`
pick aspects: base (`desktop` or `server`, which include `common`), desktop
environment (`tiling-desktop`), hardware, services. It also sets
`nunix.hosts.<h>` and calls `config.flake.lib.mkNixos "<system>" "<h>"`. `mkNixos`
adds `fleet`, `disko` and `constants`. Home Manager users get aspects through
`home-manager.sharedModules` (all users) or `home-manager.users.<u>.imports` (primary user).

## Registries and constants

- `nunix.hosts.<h>` (`system/fleet.nix`): inventory (user, tailscale IPs, ssh keys). Read the current host via `config.nunix.self`.
- `nunix.builders.<h>` (`services/builder.nix`): hosts running nix-grpc-daemon. Registering adds the daemon aspect to that host.
- `nunix.workstations.<h> = { }` (`desktop/workstation.nix`): registers a builder and adds `cad` and `voxtype-server`.
- `config.constants.*` (`generic.constants`): `systemEmail`, `publicDomain`, `privateDomain`, `tailnetDomain`. Use them, never hardcode domains.

## Validation

There is no test suite. For any change, evaluate all five hosts
(`nix eval --raw .#nixosConfigurations.<h>.config.system.build.toplevel.drvPath`) and
compare drvPaths with the parent commit. A refactor must give identical drvPaths.
Any difference must be explained with `nix-diff` as ordering or intended. Also run
`nix fmt .` and `nix flake check` when feasible.

## Commits

Short imperative message with a scope prefix: `dendritic:`, `tv:`, `update:`,
`desktop:`. `slop:` is ONLY for changes to AI or agent configs (`modules/apps/ai/`,
`ai/`, AGENTS.md files, `.opencode/`), not for AI-written commits. No body.

## Conventions

- Prefer systemd over bash for state. Users: `mutableUsers = false`, sops password hash, fish, `pam.rssh`.
- Firewall is nftables-only; `tailscale0` is trusted. Servers run tailscale `--ssh` with `tag:server`.
- Prefer `singleton` over single-item lists. Use `inherit (lib.<full.path>) foo;` (`lib.lists.head`), never `lib.foo` inline and no bare `inherit (lib)` unless top-level.
- Use `${somePkg}` or `getExe`/`getExe'` over bare command names in scripts and aliases (shell abbreviations use bare names).
- Use `with` to enumerate packages and extensions (not when `config` could be shadowed).
- Blank line between unrelated options. Nest attrsets under a shared prefix; flat dotted attrs only for exactly one attr.
- Never duplicate module options in `let`; reference `config.*`. `let` is for derivations, helpers, `getExe`.
- Destructure arguments where clear. Prefer `foo.bar = mkIf c v;` over `foo = mkIf c { bar = v; };`.
- `/* lang */` before multiline code strings. Section comments are uppercase without period (`# DOCK`).
- Inline packages use `pkgs.callPackage ({ stdenv }: ...) { }`; inline source uses `writeText` in `src`.
- No `builtins.` in modules, never `rec`, no `toString` on paths (`"${path}"`), no short CLI flags in scripts.
- Scripts in `scripts/` are uv scripts (`#!/usr/bin/env -S uv run --script` with an inline `# /// script` block); prefer the standard library.
- Search options with `nh search options <opt>`; check units with `systemctl show <unit> -P <prop>` and `systemd-analyze verify`.

## Per-folder context

- `modules/nix/AGENTS.md`: flake-parts, mkNixos, deploy, ISO, devShell.
- `modules/hosts/AGENTS.md`: adding a host, per-host notes.
- `modules/system/AGENTS.md`: base aspects, Home Manager wiring, declutter log, unused aspects.
- `modules/desktop/AGENTS.md`: desktop base, tiling desktop, workstation, tablet mode, shares.
- `modules/server/AGENTS.md`: server base, ingress WireGuard.
- `modules/services/AGENTS.md`: homelab helpers, builder, hindsight, CI, services; `services/observability/AGENTS.md`; `services/authentik/AGENTS.md`.
- `modules/apps/AGENTS.md`, `modules/apps/ai/AGENTS.md`: app aspects, agent tooling.
