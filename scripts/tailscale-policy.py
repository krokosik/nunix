#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Render, test, compare and explicitly apply a private Nix tailnet policy."""

import argparse
import difflib
import json
import os
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path


class Abort(Exception):
    pass


def run(*args):
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode:
        # sops errors can contain credential material: do not echo subprocess output.
        raise Abort(f"{args[0]} failed (exit {result.returncode})")
    return result.stdout


def request(url, *, data=None, token=None, etag=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if etag:
        headers["If-Match"] = etag
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            return response.read(), response.headers
    except urllib.error.HTTPError as error:
        # Policy errors are useful; token endpoint responses are never displayed.
        detail = error.read().decode() if token else "OAuth credential exchange failed"
        raise Abort(f"HTTP {error.code}: {detail}") from None


def authenticate(credentials):
    body = urllib.parse.urlencode({
        "client_id": credentials["client_id"],
        "client_secret": credentials["client_secret"],
        "grant_type": "client_credentials",
    }).encode()
    req = urllib.request.Request(
        "https://api.tailscale.com/api/v2/oauth/token", data=body,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            return json.load(response)["access_token"]
    except urllib.error.HTTPError as error:
        raise Abort(f"OAuth exchange failed (HTTP {error.code})") from None


def pretty(value):
    return json.dumps(value, indent=2, sort_keys=True) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["render", "test", "diff", "apply"])
    parser.add_argument("--secrets-dir", type=Path, help="test/render a local secrets checkout")
    args = parser.parse_args()
    if args.action == "apply" and args.secrets_dir:
        raise Abort("apply uses the locked my-secrets revision; commit, push and update the lock first")
    source = args.secrets_dir or Path(os.environ["NUNIX_POLICY_SECRETS"])
    arguments_path = json.dumps(os.environ["NUNIX_POLICY_ARGUMENTS"]).replace("${", "\\${")
    policy = json.loads(run(
        "nix", "eval", "--json", "--file", str(source / "tailscale/policy.nix"),
        "--apply", f"policy: policy (builtins.fromJSON (builtins.readFile {arguments_path}))",
    ))
    if args.action == "render":
        print(pretty(policy), end="")
        return
    credentials_path = source / "common/tailscale-policy.yaml"
    if not credentials_path.is_file():
        raise Abort(f"missing {credentials_path}; see README.md for credential setup")
    credentials = json.loads(run("sops", "--decrypt", "--output-type", "json", str(credentials_path)))
    token = authenticate(credentials)
    tailnet = urllib.parse.quote(credentials["tailnet"], safe="")
    url = f"https://api.tailscale.com/api/v2/tailnet/{tailnet}/acl"
    data = json.dumps(policy).encode()
    if args.action in ("test", "apply"):
        result, _ = request(url + "/validate", data=data, token=token)
        if result and json.loads(result).get("errors"):
            raise Abort(result.decode())
        print("Policy validation and tests passed.")
        if args.action == "test":
            return
    current, headers = request(url, token=token)
    if args.action == "diff":
        # Accept: application/json requests ordinary JSON rather than HuJSON.
        print("".join(difflib.unified_diff(
            pretty(json.loads(current)).splitlines(keepends=True),
            pretty(policy).splitlines(keepends=True), fromfile="live", tofile="proposed",
        )), end="")
        return
    etag = headers.get("ETag")
    if not etag:
        raise Abort("server returned no ETag; refusing an unconditional policy update")
    request(url, data=data, token=token, etag=etag)
    print("Applied the locked policy.")


if __name__ == "__main__":
    try:
        main()
    except (Abort, KeyError, ValueError, OSError, urllib.error.URLError) as error:
        print(f"tailscale-policy: {error}", file=sys.stderr)
        sys.exit(1)
