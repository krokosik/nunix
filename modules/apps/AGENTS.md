# modules/apps

Applications are defined as aspects, mostly for Home Manager; some configure
NixOS. Agent tooling is covered in `ai/AGENTS.md`.

## Where an app gets imported

An app aspect does nothing until something imports it. Pick the owner by audience:

- All users on every host receive `shared-common`; desktop users also receive
  `shared-desktop`.
- The primary user receives `private-common` on every host and `private-desktop`
  on desktops.
- NixOS app aspects are imported by the desktop base, a workstation registry or
  an individual host, according to their audience.

## Adding an app

1. Grep for the name (`grep -rn "homeManager\.<name>\b" modules`), create `apps/<name>.nix`
   (`apps/<name>/default.nix` when it needs extra files; `_`-prefix helpers).
2. Add it to exactly one aggregate above. Never also import it from a host.
3. Take `inputs` from the outer function, `osConfig` inside Home Manager for host facts.
4. Profile it for XDG directory compliance. Record the observed paths and tested mitigations; do not assume a setting works without checking the resulting files.

## Gotchas

- Profile applications for XDG directory compliance and verify where they
  actually write data; record tested mitigations in the app aspect.
- VoxType has both a desktop client and an optional Whisper server; see
  `modules/desktop/AGENTS.md` for its host and runtime behavior.
- Use `modules/system/home-declutter.nix` only for home-directory clutter fixes for applications that do not have their own aspect in this configuration. When an app has an aspect here, put its XDG and home-directory behavior in that app aspect instead.
- Log each home-declutter attempt and its findings in `modules/system/HOME-CLUTTER.md`.
