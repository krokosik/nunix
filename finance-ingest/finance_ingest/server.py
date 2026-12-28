"""Receive forwarded confirmation e-mails over HTTP and book them in Sure.

The Cloudflare Email Worker posts the raw message (RFC 5322 bytes, unchanged)
and turns the status into the SMTP answer:

- 200: booked, or already booked.
- 403, 413, 422: permanent; the worker rejects the e-mail and the sender gets a bounce.
- 503: temporary; the worker fails and the sender retries later.

Nothing is written to disk. Logs carry outcomes and counts, never content.
"""

import email
import email.policy
import json
import logging
import os
import socket
import threading
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import dkim

from . import book, mtfi
from .sure import Sure, SureUnavailable

log = logging.getLogger("finance-ingest")

MAX_MESSAGE_BYTES = 10 * 1024 * 1024
MAX_DOCUMENTS = 20


class Rejected(Exception):
    def __init__(self, status: HTTPStatus, reason: str):
        super().__init__(reason)
        self.status = status
        self.reason = reason


def verified_dkim_domains(raw: bytes) -> set[str]:
    message = email.message_from_bytes(raw, policy=email.policy.compat32)
    count = len(message.get_all("DKIM-Signature") or [])
    verifier = dkim.DKIM(raw)
    domains = set()
    for index in range(count):
        try:
            if verifier.verify(idx=index):
                domains.add(verifier.domain.decode().lower())
        except dkim.DKIMException:
            continue
    return domains


def is_trusted(domains: set[str], trusted: list[str]) -> bool:
    return any(d == t or d.endswith("." + t) for d in domains for t in trusted)


def pdf_attachments(raw: bytes) -> list[bytes]:
    message = email.message_from_bytes(raw, policy=email.policy.default)
    documents = []
    for part in message.walk():
        filename = (part.get_filename() or "").lower()
        if part.get_content_type() == "application/pdf" or filename.endswith(".pdf"):
            payload = part.get_payload(decode=True)
            if payload:
                documents.append(payload)
    return documents


def parse_document(socket_path: str, pdf: bytes) -> mtfi.Confirmation | None:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(60)
        try:
            connection.connect(socket_path)
            connection.sendall(pdf)
            connection.shutdown(socket.SHUT_WR)
            response = b"".join(iter(lambda: connection.recv(65536), b""))
        except OSError as error:
            raise SureUnavailable(f"parser unavailable: {error.__class__.__name__}") from None
    result = json.loads(response)
    if "error" in result:
        raise Rejected(HTTPStatus.UNPROCESSABLE_ENTITY, result["error"])
    if "skip" in result:
        return None
    return mtfi.Confirmation.from_json(result["confirmation"])


class Ingest:
    def __init__(self, config: dict, sure: Sure):
        self.config = config
        self.sure = sure
        # Booking reads the account's trades, then writes: one message at a time.
        self.lock = threading.Lock()

    def handle(self, raw: bytes) -> dict:
        domains = verified_dkim_domains(raw)
        if not is_trusted(domains, self.config["trustedDkimDomains"]):
            log.info("rejected: no trusted DKIM signature (verified: %s)", sorted(domains) or "none")
            raise Rejected(HTTPStatus.FORBIDDEN, "sender not authenticated")

        documents = pdf_attachments(raw)
        if not documents:
            raise Rejected(HTTPStatus.UNPROCESSABLE_ENTITY, "no PDF attachment")
        if len(documents) > MAX_DOCUMENTS:
            raise Rejected(HTTPStatus.UNPROCESSABLE_ENTITY, "too many attachments")
        # Checked here: the parser stops reading at the limit, and the broken pipe
        # would turn a permanent rejection into a retry.
        if any(len(pdf) > mtfi.MAX_PDF_BYTES for pdf in documents):
            raise Rejected(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, "attachment too large")

        # Parse every document before writing anything, so a message is booked whole or not at all.
        parsed = [parse_document(self.config["parserSocket"], pdf) for pdf in documents]
        confirmations = [c for c in parsed if c is not None]
        if not confirmations:
            raise Rejected(HTTPStatus.UNPROCESSABLE_ENTITY, "no confirmation among the attachments")
        with self.lock:
            result = book.book(self.sure, self.config["sureAccount"], confirmations)
        log.info(
            "booked %d of %d confirmation(s), %d chain gap(s), DKIM: %s",
            result["booked"],
            len(confirmations),
            result["gaps"],
            sorted(domains),
        )
        return result


def make_handler(ingest: Ingest):
    class Handler(BaseHTTPRequestHandler):
        server_version = "finance-ingest"
        sys_version = ""

        def log_message(self, format, *args):  # noqa: A002 - signature from the base class
            pass  # Request lines go nowhere; outcomes are logged by Ingest.

        def reply(self, status: HTTPStatus, body: dict) -> None:
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            if self.path != "/ingest":
                return self.reply(HTTPStatus.NOT_FOUND, {"error": "not found"})
            try:
                length = int(self.headers.get("Content-Length", ""))
            except ValueError:
                return self.reply(HTTPStatus.LENGTH_REQUIRED, {"error": "length required"})
            if length > MAX_MESSAGE_BYTES:
                return self.reply(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "message too large"})
            raw = self.rfile.read(length)
            try:
                return self.reply(HTTPStatus.OK, ingest.handle(raw))
            except Rejected as error:
                log.info("rejected: %s", error.reason)
                return self.reply(error.status, {"error": error.reason})
            except SureUnavailable as error:
                log.warning("deferred: %s", error)
                return self.reply(HTTPStatus.SERVICE_UNAVAILABLE, {"error": "try again later"})
            except Exception as error:  # noqa: BLE001 - unknown failures are retried, not bounced
                log.error("deferred: unexpected %s", error.__class__.__name__)
                return self.reply(HTTPStatus.SERVICE_UNAVAILABLE, {"error": "try again later"})

    return Handler


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    config = json.loads(Path(os.environ["FINANCE_INGEST_CONFIG"]).read_text())
    api_key = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "sure-api-key").read_text().strip()
    ingest = Ingest(config, Sure(config["sureUrl"], api_key))
    server = ThreadingHTTPServer((config["listenAddress"], config["port"]), make_handler(ingest))
    log.info("listening on %s:%d", config["listenAddress"], config["port"])
    server.serve_forever()
