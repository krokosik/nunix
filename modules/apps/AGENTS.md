# modules/apps

One aspect per application. Most are Home Manager aspects (`flake.modules.homeManager.<app>`); a few
are NixOS aspects (`aptos`, `cad`, `desktop-packages`, `flatpak`, `mathematica`, `podman`, `voxtype`, `wine`).
Agent tooling lives in `ai/` (see `ai/AGENTS.md`).

## Where an app gets imported

An app aspect does nothing until something imports it. Pick the owner by audience:

- All users on every host: `shared-common` in `modules/system/hm-shared.nix` (btop, fastfetch, fish, git-common, starship, xdg).
- All desktop users: `shared-desktop` (ghostty, neovim, vscodium, zen, desktop-apps).
- Primary user on desktops: `private-desktop` (beeper, browse, gh, gitea-cli, restic, syncthing, zotero, hindsight).
- Primary user on every host: `private-common` (git, agent skills, slop, mcp).
- NixOS apps: imported by `modules/desktop/desktop.nix` (aptos, desktop-packages, flatpak, podman, voxtype, wine)
  or by a workstation (`cad`, `voxtype-server`) or one host (`mathematica` on lindbladian).

## Adding an app

1. Grep for the name (`grep -rn "homeManager\.<name>\b" modules`), create `apps/<name>.nix`
   (`apps/<name>/default.nix` when it needs extra files; `_`-prefix helpers).
2. Add it to exactly one aggregate above. Never also import it from a host.
3. Take `inputs` from the outer function, `osConfig` inside Home Manager for host facts.
4. Profile it for XDG dir compliance, suggest mitigations and test that it does not clutter the home dir.

## Gotchas

- `zen/` keeps profile state with `zen-preserve-profile.sh`.
- `voxtype.nix` hosts both the client and the whisper-server option (`nunix.voxtype.server`); see `modules/desktop/AGENTS.md`.
- Home directory clutter fixes belong in `modules/system/home-declutter.nix`, logged in `modules/system/HOME-CLUTTER.md`.
