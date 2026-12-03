# modules/apps/ai

Agent tooling for Claude Code, Codex, opencode and friends. Everything here is Home Manager.
Changes here use the `slop:` commit prefix.

## Aspects

- `skills.nix` (`agent-skill-packages`): selects skill folders from non-flake `# AGENT SKILLS` inputs in
  `flake.nix`, packages them with `ai/package-skills.nix` (`installAgentSkills` from nixpkgs-unstable, because the stable pin lacks
  the hook), and fills `nunix.agentSkills.sources`. It imports `agent-skills`. Update a collection with
  `nix flake update <input>`.
- `agent-skills.nix` (`agent-skills`): defines `nunix.agentSkills.sources` and links each source into every
  enabled agent's skill directory. Modules register whole skill directories there; do not add per-agent links
  or inspect package outputs during evaluation.
- `agent-hooks.nix` (`agent-hooks`): `nunix.agentHooks.<name>.<Event>`, the single place for lifecycle hooks. It renders
  Claude Code `settings.hooks` and Codex `[hooks]`, computing the trust hashes Codex needs. Never let a tool's installer
  write hooks (`rtk init --codex`, `npx ... install`); declare what it would write. opencode has no command hooks; use
  `programs.opencode.settings.plugin`.
- `slop.nix` (`slop`): configures the agents (permissions, read-only command allowlist with `rtk` variants, shared
  NixOS environment context from `ai/context/nixos-environment.md`, codex config). Imports `agent-hooks`.
- `mcp.nix` (`mcp`): MCP servers (codebase-memory).
- `rea.nix` (`rea`), `computer-use.nix` (`computer-use`), `agent-workspace.nix` (`agent-workspace`): opt-in tools imported
  per host (lindbladian and horus add them to the primary user's imports).

## Dependency on `private-common`

`rea` and `agent-workspace` set `nunix.agentSkills.sources.<name>`. That option exists only when `agent-skills` is
imported, which happens via `private-common` -> `agent-skill-packages` -> `agent-skills`. Import them only for the
primary user, who also gets `private-common`. A host that adds `rea` without `private-common` fails evaluation.
`slop` imports `agent-hooks`.

## Rules

- `ai/skills/` holds personal skills written in this repo only. Never copy a third-party skill into it; add an input.
- Skill collections are selected explicitly (`names` lists); automatic discovery is disabled.
- Agent docs: root and per-folder `AGENTS.md` are the source of truth; `.opencode/agents/` points at them.
- There is no root `CLAUDE.md`, so there are no per-folder `CLAUDE.md` files either.

## Adding an agent tool

1. Grep the aspect name; add `apps/ai/<tool>.nix`.
2. Register skills in `nunix.agentSkills.sources`, hooks in `nunix.agentHooks`.
3. Import it from `private-common` (everyone) or a host's primary-user imports (opt-in).
