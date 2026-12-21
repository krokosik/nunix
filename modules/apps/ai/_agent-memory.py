"""Shared, capped agent memory in the style of Hermes Agent.

Two stores hold short entries: MEMORY.md for facts about the environment and
projects, USER.md for the user's profile and preferences. Each has a hard
character cap, so an agent that wants to add more has to consolidate first.

Several agents on several machines write to the stores, and the machines share
files through Syncthing, which has no cross-machine lock. So the shared state is
an operation log: each machine appends only to its own log/<host>.jsonl, which
therefore never conflicts. The Markdown files are rendered locally by replaying
every machine's log in order; they are never synced. Concurrent adds on
different machines are all kept. Two replaces of one entry resolve to the later;
a remove wins over any replace, earlier or later, so a forgotten entry never
comes back. A local lock serialises writers on one machine.

Operations are ordered by a Lamport-style time: a new operation is stamped after
every operation this machine has seen, so a peer whose clock runs ahead cannot
make a remove or replace sort before the entry it acted on.

Removing or replacing an entry must erase its text, not just hide it. Each
machine therefore blanks, in its own log only, the text of every operation that
a later remove or replace has made obsolete. It does so on every write and every
render, and every machine renders when logs arrive, so the text leaves all logs.
"""

import argparse
import datetime
import subprocess
import fcntl
import json
import os
import socket
import sys
import tempfile
import time
import uuid
from pathlib import Path

SEPARATOR = "\n§\n"
STORES = {
    "memory": ("MEMORY.md", 2200, "notes about the environment, projects and conventions"),
    "user": ("USER.md", 1375, "the user's profile and preferences"),
}
GUIDANCE = """\
This is your shared memory, the same for Claude Code, Codex and opencode on every
machine. It is a snapshot from session start. Manage it with the `agent-memory`
command (see the agent-memory skill): save only durable facts and corrections,
never session progress, and consolidate when a store is full.
Past sessions of every harness and machine are searchable through the `deja`
MCP tools. Search them before asking the user about earlier work."""


def write_atomic(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(text)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise


def read_operations(log: Path) -> list[dict]:
    """Every machine's operations in time order, each once.

    Operation ids deduplicate, so a Syncthing conflict copy (which should not
    occur with one writer per file) is harmless. A line cut short by a sync in
    progress is skipped until the rest arrives.
    """
    operations: dict[str, dict] = {}
    for path in sorted(log.glob("*.jsonl")):
        # Not splitlines(): it also splits on U+2028 and others, which JSON
        # leaves unescaped inside strings.
        for line in path.read_text(encoding="utf-8").split("\n"):
            try:
                operation = json.loads(line)
                operations[operation["id"]] = operation
            except (json.JSONDecodeError, KeyError, TypeError):
                continue
    return sorted(operations.values(), key=order)


def order(operation: dict) -> tuple[int, str]:
    return operation.get("time", 0), operation["id"]


def next_time(operations: list[dict]) -> int:
    return max([time.time_ns(), *(order(operation)[0] + 1 for operation in operations)])


def obsolete(operations: list[dict]) -> set[str]:
    """Ids of operations whose text no longer shows in any entry.

    That is a text replaced or removed later, or a replace of an entry that no
    longer existed. No later operation can bring such text back.
    """
    current: dict[tuple[str, str], str] = {}
    gone: set[str] = set()
    for operation in operations:
        key = (operation.get("store"), operation.get("entry"))
        kind = operation.get("op")
        if kind == "add":
            current[key] = operation["id"]
        elif kind == "replace":
            if key in current:
                gone.add(current[key])
                current[key] = operation["id"]
            else:
                gone.add(operation["id"])
        elif kind == "remove" and key in current:
            gone.add(current.pop(key))
    return gone


def compact(log: Path, host: str, operations: list[dict]) -> None:
    """Blank obsolete text in this machine's own log."""
    own = log / f"{host}.jsonl"
    if not own.exists():
        return
    gone = obsolete(operations)
    lines = own.read_text(encoding="utf-8").split("\n")
    changed = False
    for index, line in enumerate(lines):
        try:
            operation = json.loads(line)
        except json.JSONDecodeError:
            continue
        if operation.get("id") in gone and operation.get("text"):
            operation["text"] = ""
            lines[index] = json.dumps(operation, ensure_ascii=False)
            changed = True
    if changed:
        write_atomic(own, "\n".join(lines))


def replay(operations: list[dict]) -> dict[str, dict[str, str]]:
    """Entries of each store, by entry id, in the order they were added."""
    stores: dict[str, dict[str, str]] = {store: {} for store in STORES}
    for operation in operations:
        entries = stores.get(operation.get("store"))
        entry = operation.get("entry")
        kind = operation.get("op")
        if entries is None or entry is None:
            continue
        if kind == "add" or (kind == "replace" and entry in entries):
            entries[entry] = operation.get("text", "")
        elif kind == "remove":
            entries.pop(entry, None)
    return stores


def render(entries: dict[str, str]) -> str:
    return SEPARATOR.join(entries.values()) + "\n" if entries else ""


def write_views(directory: Path, stores: dict[str, dict[str, str]]) -> None:
    for store, (name, _, _) in STORES.items():
        path = directory / name
        text = render(stores[store])
        if not path.exists() or path.read_text(encoding="utf-8") != text:
            write_atomic(path, text)


def find_matches(entries: dict[str, str], needle: str) -> list[str]:
    """The entry containing NEEDLE, or all of them if they are identical.

    Two machines can add the same fact before they sync; no substring tells
    the copies apart, so they are handled together.
    """
    matches = [entry for entry, text in entries.items() if needle in text]
    if not matches or len({entries[entry] for entry in matches}) > 1:
        sys.exit(f"agent-memory: '{needle}' matches {len(matches)} different entries; give a unique substring")
    return matches


def entry_text(text: str) -> str:
    text = text.strip()
    if not text:
        sys.exit("agent-memory: entries must not be empty")
    if "§" in text:
        sys.exit("agent-memory: entries must not contain '§'")
    return text


def snapshot(stores: dict[str, dict[str, str]]) -> str:
    sections = [GUIDANCE]
    for store, (name, cap, purpose) in STORES.items():
        text = render(stores[store])
        sections.append(f"## {name} ({purpose}; {len(text)}/{cap} chars)\n\n{text.strip() or '(empty)'}")
    return "\n\n".join(sections)


def main() -> None:
    parser = argparse.ArgumentParser(prog="agent-memory", description=__doc__.splitlines()[0])
    parser.add_argument("--user", action="store_const", const="user", default="memory", dest="store", help="edit USER.md instead of MEMORY.md")
    commands = parser.add_subparsers(dest="command", required=True)
    show = commands.add_parser("show", help="print both stores with usage")
    show.add_argument("--hook", choices=("claude-code", "codex"), help="print as SessionStart hook output")
    commands.add_parser("doctor", help="report stores, peer logs and render health without writing")
    commands.add_parser("path", help="print the memory directory")
    commands.add_parser("render", help="rewrite MEMORY.md and USER.md from the logs")
    add = commands.add_parser("add", help="append an entry")
    add.add_argument("text")
    replace = commands.add_parser("replace", help="replace the entry containing OLD")
    replace.add_argument("old")
    replace.add_argument("text")
    remove = commands.add_parser("remove", help="remove the entry containing OLD")
    remove.add_argument("old")
    arguments = parser.parse_args()

    directory = Path(os.environ.get("AGENT_MEMORY_DIR", Path.home() / ".local/share/agent-memory"))
    host = os.environ.get("AGENT_MEMORY_HOST") or socket.gethostname()
    log = directory / "log"

    if arguments.command == "path":
        print(directory)
        return

    if arguments.command in ("show", "doctor"):
        operations = read_operations(log)
        stores = replay(operations)
        if arguments.command == "show":
            text = snapshot(stores)
            if arguments.hook:
                text = json.dumps({"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": text}})
            print(text)
        else:
            report = {"directory": str(directory), "stores": {}, "peer_logs": sorted(p.name for p in log.glob("*.jsonl"))}
            for store, (name, cap, _) in STORES.items():
                history = [op for op in operations if op.get("store") == store]
                latest = history[-1] if history else None
                view = directory / name
                text = render(stores[store])
                report["stores"][name] = {
                    "chars": len(text), "cap": cap, "entries": len(stores[store]),
                    "last_operation": latest.get("op") if latest else None,
                    "last_operation_at": datetime.datetime.fromtimestamp(latest["time"] / 1e9, datetime.timezone.utc).isoformat() if latest else None,
                    "view_current": view.exists() and view.read_text(encoding="utf-8") == text,
                }
            try:
                result = subprocess.run([os.environ.get("AGENT_MEMORY_SYSTEMCTL", "systemctl"), "--user", "show", "agent-memory-render.service", "agent-memory-render.path", "--property=Id,ActiveState,Result,ExecMainStatus"], capture_output=True, text=True, timeout=5)
                report["render_units"] = {"available": result.returncode == 0, "details": result.stdout.strip() if result.returncode == 0 else result.stderr.strip()}
            except (OSError, subprocess.TimeoutExpired) as error:
                report["render_units"] = {"available": False, "details": str(error)}
            home = Path.home()
            xdg = Path(os.environ.get("XDG_CONFIG_HOME", home / ".config"))
            configs = {
                "codex": Path(os.environ.get("CODEX_HOME", xdg / "codex")) / "config.toml",
                "claude-code": Path(os.environ.get("CLAUDE_CONFIG_DIR", xdg / "claude")) / "settings.json",
                "opencode": xdg / "opencode/opencode.json",
            }
            report["configuration_evidence"] = {}
            for harness, path in configs.items():
                try:
                    content = path.read_text(encoding="utf-8")
                    configured = ("agent-memory" in content and "SessionStart" in content) if harness != "opencode" else all(name in content for name in ("MEMORY.md", "USER.md"))
                    report["configuration_evidence"][harness] = {"path": str(path), "memory_reference_found": configured}
                except OSError as error:
                    report["configuration_evidence"][harness] = {"path": str(path), "unavailable": str(error)}
            report["usage_evidence"] = "Operations prove writes only; audit session transcripts separately for loading and subsequent use."
            print(json.dumps(report, indent=2))
        return

    directory.mkdir(parents=True, exist_ok=True)
    with open(directory / ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        operations = read_operations(log)
        stores = replay(operations)

        if arguments.command == "render":
            compact(log, host, operations)
            write_views(directory, stores)
            return

        entries = stores[arguments.store]
        if arguments.command == "add":
            new = [{"op": "add", "entry": uuid.uuid4().hex, "text": entry_text(arguments.text)}]
        elif arguments.command == "replace":
            # Identical copies collapse into the first.
            first, *rest = find_matches(entries, arguments.old)
            new = [{"op": "replace", "entry": first, "text": entry_text(arguments.text)}]
            new += [{"op": "remove", "entry": entry} for entry in rest]
        else:
            new = [{"op": "remove", "entry": entry} for entry in find_matches(entries, arguments.old)]
        start = next_time(operations)
        for index, operation in enumerate(new):
            operation |= {"id": uuid.uuid4().hex, "time": start + index, "store": arguments.store, "host": host}

        before = len(render(entries))
        operations = sorted([*operations, *new], key=order)
        if operations[len(operations) - len(new):] != new:
            sys.exit("agent-memory: new operations do not sort last; refusing to write")
        stores = replay(operations)
        text = render(stores[arguments.store])
        name, cap, _ = STORES[arguments.store]
        # Concurrent adds on other machines can push a store past its cap; any
        # write that shrinks it is still allowed, so consolidation stays possible.
        if len(text) > cap and len(text) >= before:
            sys.exit(
                f"agent-memory: {name} would hold {len(text)}/{cap} chars. "
                "Merge or remove entries first (replace, remove), then retry."
            )

        own = log / f"{host}.jsonl"
        existing = own.read_text(encoding="utf-8") if own.exists() else ""
        write_atomic(own, existing + "".join(json.dumps(operation, ensure_ascii=False) + "\n" for operation in new))
        compact(log, host, operations)
        write_views(directory, stores)
    print(f"{name}: {len(text)}/{cap} chars, {len(stores[arguments.store])} entries")


if __name__ == "__main__":
    main()
