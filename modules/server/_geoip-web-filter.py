#!/usr/bin/env python3
"""Refresh IPdeny country sets together, keeping a validated last-good cache."""

import argparse
import fcntl
import ipaddress
import os
from pathlib import Path
import subprocess
import tempfile
import urllib.request


def networks(text, version):
    result = set()
    for line in text.splitlines():
        if not line.strip():
            continue
        network = ipaddress.ip_network(line.strip())
        if network.version != version or network.prefixlen == 0:
            raise ValueError(f"Invalid IPv{version} country range: {line}")
        result.add(network)
    if not result:
        raise ValueError(f"Empty IPv{version} country list")
    return [str(n) for n in ipaddress.collapse_addresses(result)]


def render(data):
    commands = []
    for version in (4, 6):
        name = f"blocked{version}"
        commands.append(f"flush set inet geoip-web-filter {name}")
        entries = data[str(version)]
        if entries:
            commands.append(
                f"add element inet geoip-web-filter {name} {{ {', '.join(entries)} }}"
            )
    commands.append("flush chain inet geoip-web-filter bootstrap")
    return "\n".join(commands) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nft", required=True)
    parser.add_argument("--lock", type=Path, required=True)
    parser.add_argument("--countries", nargs="+", required=True)
    parser.add_argument("--state", type=Path, default=Path("/var/lib/geoip-web-filter"))
    args = parser.parse_args()
    countries = sorted(set(args.countries))
    cache = args.state / "sets.nft"
    data = {}
    for version in (4, 6):
        entries = []
        for country in countries:
            name = country.lower()
            url = (
                f"https://www.ipdeny.com/ipblocks/data/aggregated/{name}-aggregated.zone"
                if version == 4 else
                f"https://www.ipdeny.com/ipv6/ipaddresses/aggregated/{name}-aggregated.zone"
            )
            with urllib.request.urlopen(url, timeout=30) as response:
                entries.extend(networks(response.read().decode("ascii"), version))
        data[str(version)] = networks("\n".join(entries), version)

    # No live rules or cached state change until every download validates.
    args.state.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=args.state, delete=False) as pending:
        pending_path = Path(pending.name)
        try:
            pending.write(render(data))
            pending.flush()
            os.fsync(pending.fileno())
            with args.lock.open("a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                subprocess.run([args.nft, "--check", "--file", pending_path], check=True)
                subprocess.run([args.nft, "--file", pending_path], check=True)
                pending_path.replace(cache)
        finally:
            pending_path.unlink(missing_ok=True)
    print(f"Loaded {len(data['4'])} IPv4 and {len(data['6'])} IPv6 country ranges.")


if __name__ == "__main__":
    main()
