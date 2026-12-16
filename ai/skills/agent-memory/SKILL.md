---
name: agent-memory
description: Use when you learn a durable fact worth keeping across sessions (a user preference or correction, an environment quirk, a project convention), when the user says "remember" or "forget", or before asking the user about earlier work. Covers the shared MEMORY.md/USER.md stores (the `agent-memory` command) and searching past sessions of every harness with the deja MCP tools.
---

# Shared agent memory

All harnesses on every user machine share two small files. Each
session starts with a snapshot of both, so anything saved here is seen by every
future session, whatever the harness or machine.

| Store | Flag | Cap | Holds |
|---|---|---|---|
| `MEMORY.md` | (default) | 2200 chars | environment facts, project conventions, tool quirks, lessons |
| `USER.md` | `--user` | 1375 chars | who the user is, preferences, corrections to how you work |

```sh
agent-memory show                          # current contents and usage
agent-memory add "text"                    # append to MEMORY.md
agent-memory --user add "text"             # append to USER.md
agent-memory replace "unique old substring" "new text"
agent-memory remove "unique old substring"
```

## What to save

- Save a fact when it will still be true and useful next month: a preference the
  user stated, a correction they made, a non-obvious environment fact, a
  convention you had to discover.
- Do not save task progress, session summaries, anything the repository or its
  AGENTS.md already says, or secrets.
- Write one fact per entry, short and specific, with the reason when it matters
  ("Use run0, not sudo: sudo is a shim").

## When a store is full

A write over the cap fails. Do not drop the new fact silently: merge related
entries into one with `replace`, remove ones that are stale or now covered by
repository docs, then add again. Shorter entries leave room for more.

## Searching past sessions

Every session of every harness on every machine is indexed by deja. Before
asking the user about earlier work ("what did we decide about X", "how did we
fix Y last time"), search with the deja MCP tools (or `deja "<query>"` in a
shell, with `--harness`, `--project` and `--since` to narrow it). Quote what you
found and name the session, so the user can check it.

Other machines' changes arrive through Syncthing and merge with yours: adds
made on two machines at once are both kept, two replaces of the same entry
resolve to the later one, and a remove always wins over a replace. If the same
fact was added twice, `remove` or `replace` with a substring of it handles both
copies (`replace` merges them into one). A store can briefly end up over its cap after such a
merge; then only writes that shrink it succeed, so consolidate first.

`remove` and `replace` erase the old text from every machine's memory log
within one sync. They do not touch past session transcripts, which deja indexes:
if the user asks to forget something sensitive, say that it remains in the
session where it came up, and point them to deleting that session.

The snapshot in your context is frozen at session start. Changes you make now
are written to disk at once but only appear in the snapshot of later sessions.
