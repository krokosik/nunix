# modules/apps/ai

Agent tooling for Claude Code, Codex, opencode and friends. Home Manager aspects configure agent tooling; selected features also expose NixOS entry aspects for the primary user.
Changes here use the `slop:` commit prefix.

## Composition

- Skill packaging selects folders from non-flake `# AGENT SKILLS` inputs in
  `flake.nix`, packages them with `ai/package-skills.nix` (`installAgentSkills` from nixpkgs),
  and fills `nunix.agentSkills.sources`. It imports `agent-skills`. Update a collection with
  `nix flake update <input>`.
- The shared `agent-skills` aspect defines `nunix.agentSkills.sources` and links each source into every
  enabled agent's skill directory. Modules register whole skill directories there; do not add per-agent links
  or inspect package outputs during evaluation.
- The `agent-hooks` aspect provides `nunix.agentHooks.<name>.<Event>`, the single place for lifecycle hooks. It renders
  Claude Code `settings.hooks` and Codex `[hooks]`, computing the trust hashes Codex needs. Never let a tool's installer
  write hooks (`rtk init --codex`, `npx ... install`); declare what it would write. opencode has no command hooks; use
  `programs.opencode.settings.plugin`.
- The `slop` aspect configures agents (permissions, read-only command allowlist with `rtk` variants, shared
  NixOS environment context from `ai/context/nixos-environment.md`, codex config). Imports `agent-hooks`.
- MCP server configuration is shared. Other tools are opt-in and imported for
  selected hosts' primary users.

## Memory, session search and the agent hub

- `agent-memory`: Hermes-style shared memory. `MEMORY.md` (2200 chars) and `USER.md` (1375 chars) in
  `nunix.agentMemory.directory` are local views rendered from `log/<host>.jsonl`, one append-only operation log
  per machine. Only `log/` is synced (the `agent-memory` Syncthing folder): each file has one writer, so updates
  made on several desktops before a sync all survive. Never sync the rendered views or write them directly; the
  `agent-memory-render` path unit re-renders them when another machine's log arrives. Operations use a
  Lamport-style time, so clock skew cannot reorder an edit before what it edited. Concurrent adds are all
  kept, the later of two replaces wins, and a remove wins over any replace; identical entries are matched together. Every render blanks, in the
  machine's own log, text that a later remove or replace made obsolete, so removal erases it fleetwide (session
  transcripts indexed by deja are out of scope). A SessionStart
  hook injects a snapshot into Claude Code and Codex; opencode reads the files as `instructions`. Agents edit them
  only through the `agent-memory` CLI (`_agent-memory.py`, which enforces the caps) and the `agent-memory` skill.
  The skill is loaded by default as Claude rules, Codex developer context and opencode instructions.
  `show` is read-only; `render` and writes regenerate views. `doctor` reports local evidence without writing.
  Codex and Claude permit access to the memory directory; active sessions retain their original sandbox.
  Claude auto-memory and Codex memories are off; do not turn them back on.
- `agent-trust`: `nunix.agentTrust.roots` (default `~/work`) is trusted by every harness. Activation merges
  `hasTrustDialogAccepted` per root into Claude's mutable `.claude.json` (trust covers subfolders) and appends a
  Codex `[projects."…"]` table per root and git repo below it (Codex trust is per exact path, not inherited).
  Do not list Codex projects in `slop.nix`; opencode has no workspace trust.
- `session-search`: deja-vu indexes every harness's sessions locally and serves them over stdio MCP (`deja`).
  Never run `deja install`: its recall hooks inject context automatically. `nunix.sessionSearch.syncPeers` runs
  `deja sync ssh --both` hourly; only the hub sets it, from the desktops that register themselves with
  `nunix.agentPeers.<host> = { }` in their host file.
- `agent-hub` (`agent-hub.nix`): the flake-level `nunix.agentHub` names one always-on desktop. It contributes
  linger and the HM `agent-hub` aspect (Claude Remote Control, `opencode serve`, `codex app-server` on the
  Tailscale address) to that host. `agent-hub-client` (in `private-desktop`) gives other desktops `oc-hub` and
  `cx-hub`. The hub and its clients read credentials from `desktop/home.yaml`,
  encrypted to the desktop Home Manager identities and the admin identity.
- `herdr`: the herdr TUI. Its integrations are captured at build time from `herdr integration install` and
  registered through `nunix.agentHooks` and `programs.opencode.cli.plugins`; never run the installer on a host.
- Hindsight (`modules/services/hindsight.nix`) is disabled and must not be re-imported alongside these.

## Dependency on `private-common`

`rea` and `agent-workspace` are selected through host `home-manager.sharedModules`.
`nixos.computer-use`, selected explicitly by hosts, enables accessibility support and shares its Home Manager aspect with every user.
`agent-skills` is imported by `shared-common`, providing the skill source options for every user.
`slop` imports `agent-hooks`; `agent-memory` and `herdr` set `nunix.agentHooks` and rely on that import.

## Rules

- `ai/skills/` holds personal skills written in this repo only. Never copy a third-party skill into it; add an input.
- Skill collections are selected explicitly (`names` lists); automatic discovery is disabled.
- Agent docs: root and per-folder `AGENTS.md` are the source of truth; `.opencode/agents/` points at them.
- There is no root `CLAUDE.md`, so there are no per-folder `CLAUDE.md` files either.

## Adding an agent tool

1. Grep the aspect name; add `apps/ai/<tool>.nix`.
2. Register skills in `nunix.agentSkills.sources`, hooks in `nunix.agentHooks`.
3. Import it from `private-common` (everyone) or a host's primary-user imports (opt-in).
