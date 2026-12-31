# AGENTS.md

NixOS flake for the nunix fleet (`osiris`, `anubis`, `lindbladian`, `horus`, `isis`)
in the dendritic pattern: flake-parts plus import-tree. Install and secrets
procedures are in `README.md`. Area-specific context lives in per-folder
`AGENTS.md` files; read the one for the folder you are changing.

## Working here

- Security first: firewall on, role-gated services, immutable users, least privilege.
- `lindbladian` is the designated build host for every flake host, including `anubis` via aarch64 emulation (see `modules/services/AGENTS.md`). Its CI workflow is configured to deploy servers after all host builds succeed. This automation does not authorize manual deployments or new deployment actions. A successful build alone does not authorize a deployment.
- Never `find /nix/store`. Use only nix3 commands. Prefer `jq` over python. Bundle
  `nix eval` probes into one call returning one JSON object. Missing binary: `, <cmd>`.
- The private `my-secrets` input is checked out at `~/work/nunix-secrets`. The
  flake needs that checkout to evaluate. Edit secrets there, then commit and push
  them to `main`. Run `nix flake update my-secrets` here and commit the resulting
  `flake.lock` with related configuration changes. The lock update pins the new
  secret revision; without it, builds use stale keys and deployment can fail
  with missing-key errors. Use the `justfile` recipes and
  `scripts/provision-secrets.py` for repeatable workflows.
- Hardware comes from nixos-facter (`hardware.facter.reportPath = ./facter.json`).

## Architecture

`flake.nix` uses flake-parts and import-tree to assemble host configurations
from reusable aspects under `modules/`. Operational install and secrets
procedures are in `README.md`.

## Dendritic rules

- Every non-`_` `.nix` file under `modules/` is a flake-parts module, loaded by import-tree.
  Files and dirs starting with `_` are skipped: use them for helpers and data
  (`_deploy.nix`, `_blueprints/`) and import them explicitly.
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
- Always assume the feature must be reusable, do not declare any host specific configurations
  or hardcoded assumptions about other modules. Prefer declaring options instead.
- avoid creating enable options, rely on importing modules instead.
- Imports of modules should always have a let ... in block that inherits nixos or homeManager as hm. The exception is an array preceded by with.

## How a host composes aspects

`hosts/<h>/default.nix` defines `flake.modules.nixos.<h>`, whose `imports`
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
(`nix eval --raw .#nixosConfigurations.<h>.config.system.build.toplevel.drvPath`).
For refactors, compare against the appropriate baseline and explain any drvPath
difference with `nix-diff` as ordering or intended. Also run
`nix fmt .` and `nix flake check` when feasible.

## Commits

Short imperative message with a scope prefix: `dendritic:`, `tv:`, `update:`,
`desktop:`. `slop:` is ONLY for changes to AI or agent configs (`modules/apps/ai/`,
`ai/`, AGENTS.md files, `.opencode/`), not for AI-written commits.

## Conventions

- Prefer systemd over bash for state. Users: `mutableUsers = false`, sops password hash, fish, `pam.rssh`.
- Firewall is nftables-only; `tailscale0` is trusted. Servers run tailscale `--ssh` with `tag:server`.
- Prefer `singleton` over single-item lists. Use `inherit (lib.<full.path>) foo;` (`lib.lists.head`), never `lib.foo` inline and no bare `inherit (lib)` unless top-level.
- Keep each bullet focused on one actionable rule or fact. State conditions and scope precisely; use separate bullets for independent requirements.
- When changing files or generated state, make each operation atomic where supported: write to a temporary path and rename into place, rather than exposing partial output.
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

Read the nearest `AGENTS.md` before changing an area.
