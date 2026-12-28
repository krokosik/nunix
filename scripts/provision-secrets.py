#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Add secrets to nunix-secrets without editing files by hand.

Every command refuses to overwrite existing values and runs only on a clean
secrets checkout that matches origin/main. It ends with a commit, a push and
`nix flake update my-secrets`. Secret values reach other programs only through
stdin or pipes, never as command-line arguments or files on disk. Run the
script on a host that is part of this flake, because the gRPC commands read
the host inventory from the local host's configuration.

If a command fails before its commit, nothing was published: run
`git reset --hard && git clean -d --force` in the secrets checkout (the
latter removes new certificate files) and run it again. If it fails after
the commit, finish by hand with `git push` in the secrets repo and
`nix flake update my-secrets`.
"""

import argparse
import getpass
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
from contextlib import contextmanager
from pathlib import Path

NUNIX = Path(__file__).resolve().parent.parent
SECRETS = NUNIX.parent / "nunix-secrets"
# Directory in the secrets repo that holds the public nix-grpc-store files
CERTS = "nix-grpc-store"
NAME = re.compile(r"^[A-Za-z0-9_-]+$")


class Abort(Exception):
    pass


def run(*args: str, input: str | None = None, cwd: Path | None = None, fds: tuple[int, ...] = ()) -> str:
    result = subprocess.run(args, input=input, cwd=cwd or SECRETS, capture_output=True, text=True, pass_fds=fds)
    if result.returncode != 0:
        raise Abort(f"`{' '.join(args[:3])}` failed:\n{result.stderr.strip()}")
    return result.stdout


@contextmanager
def pipes(*values: str):
    """Write each value into a pipe and yield /dev/fd paths that a child process can read."""
    fds = []
    try:
        for value in values:
            data = value.encode()
            read, write = os.pipe()
            fds += [read, write]
            # Pipe capacity varies, but a pipe always holds at least PIPE_BUF
            # bytes, so a value that fits is written before any reader starts
            limit = os.fpathconf(write, "PC_PIPE_BUF")
            if len(data) > limit:
                raise Abort(f"value of {len(data)} bytes is larger than the {limit} byte pipe limit")
            os.write(write, data)
            os.close(fds.pop())
        yield [f"/dev/fd/{fd}" for fd in fds], tuple(fds)
    finally:
        for fd in fds:
            os.close(fd)


# SECRETS REPO


def ensure_ready(*tools: str) -> None:
    for tool in ("git", "nix", "sops", *tools):
        if shutil.which(tool) is None:
            raise Abort(f"missing {tool}; run inside `just dev`")
    if not (SECRETS / ".sops.yaml").is_file():
        raise Abort(f"missing secrets repo or sops config at {SECRETS}")
    if run("git", "status", "--porcelain"):
        raise Abort("secrets repo has uncommitted changes; finish or reset those first")
    if run("git", "branch", "--show-current").strip() != "main":
        raise Abort("switch the secrets repo to main first")
    run("git", "fetch", "origin", "main")
    if run("git", "rev-parse", "HEAD") != run("git", "rev-parse", "origin/main"):
        raise Abort("secrets repo main is not synced with origin/main")


def sops_path(*keys: str) -> str:
    return "".join(f"[{json.dumps(key)}]" for key in keys)


def decrypt(file: str) -> dict:
    return json.loads(run("sops", "decrypt", "--output-type", "json", file))


def lookup(data: dict, *keys: str) -> object:
    """Return the value at keys, or None if a key is missing.

    Aborts if a parent key exists but holds a plain value instead of a
    mapping, because `sops set` would replace that value.
    """
    value: object = data
    for depth, key in enumerate(keys):
        if value is None:
            return None
        if not isinstance(value, dict):
            raise Abort(f"{sops_path(*keys[:depth])} holds a value, not a mapping; refusing to replace it")
        value = value.get(key)
    return value


def store(file: str, value: str, *keys: str) -> None:
    run("sops", "set", "--value-stdin", file, sops_path(*keys), input=json.dumps(value))


def publish(message: str, expected: list[str]) -> None:
    status = run("git", "status", "--porcelain", "--untracked-files=all")
    changed = {line[3:] for line in status.splitlines()}
    if changed != set(expected):
        raise Abort(f"unexpected changes in secrets repo, refusing to commit: {sorted(changed ^ set(expected))}")
    run("git", "add", "--", *expected)
    run("git", "diff", "--cached", "--check")
    run("git", "commit", "--message", message)
    run("git", "push", "origin", "main")
    run("nix", "flake", "update", "my-secrets", cwd=NUNIX)
    print(f"Published: {message}")


def require_file(file: str) -> None:
    if not (SECRETS / file).is_file():
        raise Abort(f"missing {file} in secrets repo")


# INVENTORY


def grpc_inventory() -> dict:
    return json.loads(run("nix", "eval", "--json", ".#nunix.grpcStore", cwd=NUNIX))


def grpc_store_inventory() -> dict:
    inventory = grpc_inventory()
    builders = inventory["builders"]
    if not builders:
        raise Abort("no nix-grpc-store builder is registered in nunix.builders")
    if len(builders) != 1:
        raise Abort(f"expected exactly one nix-grpc-store builder, found {sorted(builders)}; refusing to choose")
    host, builder = next(iter(builders.items()))
    return {
        "host": host,
        "trustedHosts": builder["trustedClients"],
        "domain": inventory["domain"],
        "tailscale": builder["tailscale"],
    }


def hindsight_inventory() -> dict:
    return json.loads(run("nix", "eval", "--json", ".#nunix.hindsight", cwd=NUNIX))


# CERTIFICATES

CA_CONFIG = """\
[req]
distinguished_name = dn
x509_extensions = ca
prompt = no
[dn]
CN = nunix nix-grpc-store CA
[ca]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
"""


def new_key() -> str:
    return run("openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256")


def new_ca(ca_key: str) -> str:
    with pipes(ca_key, CA_CONFIG) as ((key, config), fds):
        return run("openssl", "req", "-x509", "-new", "-sha256", "-days", "3650", "-key", key, "-config", config, fds=fds)


def issue(ca_key: str, ca_cert: str, cn: str, usage: str) -> tuple[str, str]:
    """Return a new key and its CA-signed certificate for cn."""
    key = new_key()
    extensions = "\n".join(
        [
            "basicConstraints = critical,CA:FALSE",
            "keyUsage = critical,digitalSignature",
            "subjectKeyIdentifier = hash",
            "authorityKeyIdentifier = keyid",
            usage,
        ]
    )
    with pipes(key) as ((key_path,), fds):
        request = run("openssl", "req", "-new", "-key", key_path, "-subj", f"/CN={cn}", fds=fds)
    serial = f"0x{secrets.randbits(127) | 1:x}"
    with pipes(ca_key, ca_cert, extensions) as ((ca_key_path, ca_path, ext_path), fds):
        cert = run(
            "openssl", "x509", "-req", "-sha256", "-days", "1825", "-set_serial", serial,
            "-CA", ca_path, "-CAkey", ca_key_path, "-extfile", ext_path,
            input=request, fds=fds,
        )  # fmt: skip
    return key, cert


def write_public(name: str, content: str) -> str:
    path = f"{CERTS}/{name}"
    if (SECRETS / path).exists():
        raise Abort(f"{path} already exists; refusing to overwrite")
    (SECRETS / CERTS).mkdir(exist_ok=True)
    (SECRETS / path).write_text(content)
    return path


# COMMANDS


def oidc(app: str, host: str) -> None:
    file = f"{host}/secrets.yaml"
    require_file(file)
    data = decrypt(file)
    # Reject partial and complete pairs alike
    if any(lookup(data, app, key) is not None for key in ("oidc_client_id", "oidc_client_secret")):
        raise Abort(f"OIDC credentials already exist for {app} on {host}; refusing to overwrite")
    store(file, secrets.token_hex(16), app, "oidc_client_id")
    store(file, secrets.token_hex(32), app, "oidc_client_secret")
    publish(f"Add {app} OIDC credentials for {host}", [file])


def subtitles(host: str) -> None:
    file = f"{host}/secrets.yaml"
    require_file(file)
    data = decrypt(file)
    providers = ("subdl", "subsource")
    if any(lookup(data, provider, "api_key") is not None for provider in providers):
        raise Abort("subtitle provider keys already exist; refusing to overwrite")
    values = {provider: getpass.getpass(f"{provider} API key: ").strip() for provider in providers}
    if not all(values.values()):
        raise Abort("both API keys are required; nothing was written")
    for provider, value in values.items():
        store(file, value, provider, "api_key")
    publish(f"Add subtitle provider keys for {host}", [file])


def sure(host: str) -> None:
    file = f"{host}/secrets.yaml"
    require_file(file)
    if lookup(decrypt(file), "sure") is not None:
        raise Abort(f"Sure secrets already exist on {host}; refusing to overwrite encryption keys")
    for key, size in (
        ("secret_key_base", 64),
        ("db_password", 32),
        ("encryption_primary_key", 32),
        ("encryption_deterministic_key", 32),
        ("encryption_key_derivation_salt", 32),
        ("oidc_client_id", 16),
        ("oidc_client_secret", 32),
    ):
        store(file, secrets.token_hex(size), "sure", key)
    publish(f"Add Sure credentials for {host}", [file])


def grpc_init() -> None:
    nunix = grpc_store_inventory()
    daemon = nunix["host"]
    # Only the servers and admin can decrypt server/secrets.yaml
    daemon_file, server_file = f"{daemon}/secrets.yaml", "server/secrets.yaml"
    for file in (daemon_file, server_file):
        require_file(file)
        if lookup(decrypt(file), "nix-grpc-store") is not None:
            raise Abort(f"nix-grpc-store secrets already exist in {file}; refusing to overwrite")

    ca_key = new_key()
    ca_cert = new_ca(ca_key)
    tailscale = nunix["tailscale"]
    names = f"DNS:{daemon},DNS:{daemon}.{nunix['domain']},IP:{tailscale['ipv4']},IP:{tailscale['ipv6']}"
    daemon_key, daemon_cert = issue(ca_key, ca_cert, daemon, f"extendedKeyUsage = serverAuth\nsubjectAltName = {names}")
    read_only_key, read_only_cert = issue(ca_key, ca_cert, "read-only", "extendedKeyUsage = clientAuth")
    signing_key = run("nix", "key", "generate-secret", "--key-name", f"{daemon}-1")
    signing_public = run("nix", "key", "convert-secret-to-public", input=signing_key)

    public = [
        write_public("ca.crt", ca_cert),
        write_public(f"{daemon}.crt", daemon_cert),
        write_public("read-only.crt", read_only_cert),
        write_public("signing-key.pub", signing_public),
    ]
    # The CA key is never declared as a sops secret, so no host decrypts it
    store(daemon_file, ca_key, "nix-grpc-store", "ca_key")
    store(daemon_file, signing_key, "nix-grpc-store", "signing_key")
    store(daemon_file, daemon_key, "nix-grpc-store", "tls_key")
    store(server_file, read_only_key, "nix-grpc-store", "read_only_key")
    publish("Add nix-grpc-store CA and credentials", [daemon_file, server_file, *public])


def grpc_cert(host: str) -> None:
    nunix = grpc_store_inventory()
    if host not in nunix["trustedHosts"]:
        raise Abort(f"{host} is not a trusted client of the registered nix-grpc-store builder")
    file = f"{host}/secrets.yaml"
    require_file(file)
    if lookup(decrypt(file), "nix-grpc-store", "tls_key") is not None:
        raise Abort(f"nix-grpc-store key already exists for {host}; refusing to overwrite")

    daemon_file = f"{nunix['host']}/secrets.yaml"
    ca_key = run("sops", "decrypt", "--extract", sops_path("nix-grpc-store", "ca_key"), daemon_file)
    ca_cert = (SECRETS / CERTS / "ca.crt").read_text()
    key, cert = issue(ca_key, ca_cert, host, "extendedKeyUsage = clientAuth")

    public = write_public(f"{host}.crt", cert)
    store(file, key, "nix-grpc-store", "tls_key")
    publish(f"Add nix-grpc-store credentials for {host}", [file, public])


def valid_pesel(pesel: str) -> bool:
    if not re.fullmatch(r"\d{11}", pesel):
        return False
    weights = (1, 3, 7, 9, 1, 3, 7, 9, 1, 3)
    return (10 - sum(int(d) * w for d, w in zip(pesel, weights)) % 10) % 10 == int(pesel[10])


def new_recipient(domain: str) -> str:
    # Unguessable, so mail to any other address is refused before DATA.
    return f"finance-{secrets.token_hex(8)}@{domain}"


def finance_ingest(host: str, domain: str) -> None:
    file = f"{host}/secrets.yaml"
    require_file(file)
    if lookup(decrypt(file), "finance_ingest") is not None:
        raise Abort(f"finance-ingest secrets already exist on {host}; refusing to overwrite")
    pesel = getpass.getpass("PESEL (the confirmations' PDF password): ").strip()
    if not valid_pesel(pesel):
        raise Abort("not a valid PESEL; nothing was written")
    api_key = getpass.getpass("Sure API key (read/write, for the ingest user): ").strip()
    if not api_key:
        raise Abort("the Sure API key is required; nothing was written")
    recipient = new_recipient(domain)
    store(file, pesel, "finance_ingest", "pesel")
    store(file, api_key, "finance_ingest", "sure_api_key")
    store(file, recipient, "finance_ingest", "recipient")
    publish(f"Add finance-ingest credentials for {host}", [file])
    print(f"Forward the confirmations to {recipient}")


def finance_ingest_address(host: str, domain: str) -> None:
    file = f"{host}/secrets.yaml"
    require_file(file)
    if lookup(decrypt(file), "finance_ingest", "recipient") is not None:
        raise Abort(f"finance-ingest already has a recipient address on {host}; refusing to overwrite")
    recipient = new_recipient(domain)
    store(file, recipient, "finance_ingest", "recipient")
    publish(f"Add the finance-ingest recipient address for {host}", [file])
    print(f"Forward the confirmations to {recipient}")


def splitpro_sync(host: str) -> None:
    file = f"{host}/secrets.yaml"
    require_file(file)
    if lookup(decrypt(file), "splitpro_sync") is not None:
        raise Abort(f"splitpro-sync secrets already exist on {host}; refusing to overwrite")
    splitpro_key = getpass.getpass("SplitPro API key (spro_…): ").strip()
    if not splitpro_key.startswith("spro_"):
        raise Abort("not a SplitPro API key; nothing was written")
    store(file, splitpro_key, "splitpro_sync", "splitpro_api_key")
    publish(f"Add splitpro-sync credentials for {host}", [file])


def hindsight() -> None:
    nunix = hindsight_inventory()
    # Share the database password between the API and database hosts.
    # Desktop clients read the Hindsight API key from common/home.yaml.
    api_file, db_file, home_file = f"{nunix['host']}/secrets.yaml", f"{nunix['databaseHost']}/secrets.yaml", "common/home.yaml"
    for file in (api_file, db_file, home_file):
        require_file(file)
    for file in (api_file, db_file):
        if lookup(decrypt(file), "hindsight") is not None:
            raise Abort(f"hindsight secrets already exist in {file}; refusing to overwrite")
    if lookup(decrypt(home_file), "hindsight_api_key") is not None:
        raise Abort(f"hindsight_api_key already exists in {home_file}; refusing to overwrite")

    db_password, api_key = secrets.token_hex(32), secrets.token_hex(32)

    store(db_file, db_password, "hindsight", "db_password")
    store(api_file, db_password, "hindsight", "db_password")
    store(api_file, api_key, "hindsight", "api_key")
    store(home_file, api_key, "hindsight_api_key")
    publish("Add hindsight secrets", sorted({api_file, db_file, home_file}))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    oidc_parser = commands.add_parser("oidc", help="generate an app's OIDC client id and secret")
    oidc_parser.add_argument("app")
    oidc_parser.add_argument("host")
    sure_parser = commands.add_parser("sure", help="generate Sure application, encryption, database and OIDC secrets")
    sure_parser.add_argument("host", nargs="?", default="osiris")
    subtitles_parser = commands.add_parser("subtitles", help="securely import SubDL and SubSource API keys")
    subtitles_parser.add_argument("host", nargs="?", default="osiris")
    commands.add_parser("grpc-init", help="create the nix-grpc-store CA, daemon and read-only credentials")
    cert_parser = commands.add_parser("grpc-cert", help="issue a trusted host's nix-grpc-store credentials")
    cert_parser.add_argument("host")
    commands.add_parser("hindsight", help="generate the Hindsight database password and API key")
    finance_parser = commands.add_parser(
        "finance-ingest", help="import the PESEL and Sure API key and generate the recipient address"
    )
    finance_parser.add_argument("domain", help="domain of the recipient address")
    finance_parser.add_argument("host", nargs="?", default="osiris")
    address_parser = commands.add_parser(
        "finance-ingest-address", help="generate the finance-ingest recipient address"
    )
    address_parser.add_argument("domain", help="domain of the recipient address")
    address_parser.add_argument("host", nargs="?", default="osiris")
    splitpro_parser = commands.add_parser("splitpro-sync", help="import the SplitPro API key of the sync")
    splitpro_parser.add_argument("host", nargs="?", default="osiris")
    args = parser.parse_args()

    try:
        for name in ("app", "host"):
            if hasattr(args, name) and not NAME.fullmatch(getattr(args, name)):
                raise Abort("names must be non-empty and contain only letters, numbers, hyphens and underscores")
        # Only certificate issuance needs openssl
        tools = ("openssl",) if args.command.startswith("grpc") else ()
        ensure_ready(*tools)
        if args.command == "oidc":
            oidc(args.app, args.host)
        elif args.command == "sure":
            sure(args.host)
        elif args.command == "subtitles":
            subtitles(args.host)
        elif args.command == "hindsight":
            hindsight()
        elif args.command == "finance-ingest":
            finance_ingest(args.host, args.domain)
        elif args.command == "finance-ingest-address":
            finance_ingest_address(args.host, args.domain)
        elif args.command == "splitpro-sync":
            splitpro_sync(args.host)
        elif args.command == "grpc-init":
            grpc_init()
        else:
            grpc_cert(args.host)
    except Abort as error:
        sys.exit(f"error: {error}")


if __name__ == "__main__":
    main()
