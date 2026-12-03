# modules/nix

Flake plumbing. Nothing here configures a machine.

## Files

- `flake-parts.nix`: `systems` (x86_64-linux, aarch64-linux), imports
  `flake-parts.flakeModules.modules` (provides `flake.modules.<class>.<name>`) and defines
  `flake.lib.mkNixos <system> <name>`.
- `dev.nix`: `perSystem` formatter (`nixfmt-tree`) and `devShells.default`
  (deploy-rs, nixfmt, nixd, nh, nix-prefetch, just, git, openssl).
- `deploy.nix` + `_deploy.nix`: `flake.deploy` (deploy-rs nodes `anubis` and `osiris`) and the deploy checks.
- `rescue-iso.nix` + `_iso/rescue.nix`: `packages.x86_64-linux.rescue-iso`.

## mkNixos

`mkNixos system name` returns `{ ${name} = nixosSystem { modules = [ fleet disko constants
<host aspect> { hostPlatform, overlays, hostName, HM constants } ]; }; }`. Hosts call it as
`flake.nixosConfigurations = config.flake.lib.mkNixos "x86_64-linux" "<h>";`. There are no
`specialArgs`; aspects get `inputs` from the flake-parts scope. Anything every host needs
(overlays, hostName) goes here; everything else belongs in an aspect.

## Deploy

`_deploy.nix` is a plain function (`{ inputs, nixosConfigurations, hosts }`), imported by `deploy.nix`.
It builds deploy-rs with the cached nixpkgs binary (matters for aarch64 activations under emulation),
sets `magicRollback`/`autoRollback`, `remoteBuild = false`, sudo via `run0 --user`, and resolves
`hostname` through the generated ssh_config and pinned known_hosts. To deploy another host, add it
to the `genAttrs [ "anubis" "osiris" ]` list. Checks only exist for x86_64-linux.
Commands: `just deploy [hosts]` (servers, with rollback), `just deploy-local`, `just deploy-remote <host>`.

## Rescue ISO

`nix build .#rescue-iso` builds a rescue image from `_iso/rescue.nix` (x86_64 only).

## Gotchas

- Changing `mkNixos` changes every host: compare all five drvPaths against the parent.
- Do not add per-host logic to `mkNixos`; add an aspect or a registry (`nunix.*`) instead.
