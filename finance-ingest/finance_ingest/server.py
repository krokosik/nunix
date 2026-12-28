"""Receive forwarded confirmation e-mails over SMTP and book them in Sure.

The edge proxy passes the sender's connection through with a PROXY protocol
header. Every message is processed before the DATA reply, so the reply is the
result and nothing is queued:

- 250: booked, or already booked.
- 550 or 552: permanent; the sender bounces the e-mail.
- 451: temporary; the sender retries later.

Only one recipient address is accepted, only after STARTTLS. Nothing is written
to disk. Logs carry outcomes and counts, never content or addresses.
"""

import asyncio
import email
import email.policy
import html
import json
import logging
import os
import re
import socket
import ssl
import threading
from pathlib import Path

import dkim
from aiosmtpd.smtp import SMTP

from . import book, mtfi
from .sure import Sure, SureUnavailable

log = logging.getLogger("finance-ingest")

MAX_MESSAGE_BYTES = 10 * 1024 * 1024
MAX_DOCUMENTS = 20

ACCEPTED = "250 2.0.0 Booked"
DEFERRED = "451 4.3.0 Try again later"


class Rejected(Exception):
    def __init__(self, reply: str, reason: str):
        super().__init__(reason)
        self.reply = reply
        self.reason = reason


def not_authenticated() -> Rejected:
    return Rejected("550 5.7.1 Sender not authenticated", "sender not authenticated")


def unprocessable(reason: str) -> Rejected:
    return Rejected(f"550 5.6.0 {reason.capitalize()}", reason)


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


LINK = re.compile(r"""https://[^\s"'<>]+""")


def links_to(raw: bytes, domains: list[str]) -> list[str]:
    """The https links to these domains or their subdomains in the message's text parts."""
    message = email.message_from_bytes(raw, policy=email.policy.default)
    links = []
    for part in message.walk():
        if part.get_content_maintype() != "text":
            continue
        for link in LINK.findall(html.unescape(part.get_content())):
            host = link.removeprefix("https://").split("/", 1)[0].split(":", 1)[0].lower()
            if is_trusted({host}, domains) and link not in links:
                links.append(link)
    return links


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
        raise unprocessable(result["error"])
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
        # Setup only: the forwarding provider's confirmation e-mail. Log its links, book nothing.
        setup = self.config.get("setupDkimDomains", [])
        if setup and is_trusted(domains, setup):
            links = links_to(raw, setup)
            for link in links:
                log.info("setup: link from %s: %s", sorted(domains), link)
            log.info("setup: accepted a message with %d link(s)", len(links))
            return {"setup": len(links)}
        if not is_trusted(domains, self.config["trustedDkimDomains"]):
            log.info("rejected: no trusted DKIM signature (verified: %s)", sorted(domains) or "none")
            raise not_authenticated()

        documents = pdf_attachments(raw)
        if not documents:
            raise unprocessable("no PDF attachment")
        if len(documents) > MAX_DOCUMENTS:
            raise unprocessable("too many attachments")
        # Checked here: the parser stops reading at the limit, and the broken pipe
        # would turn a permanent rejection into a retry.
        if any(len(pdf) > mtfi.MAX_PDF_BYTES for pdf in documents):
            raise Rejected("552 5.3.4 Attachment too large", "attachment too large")

        # Parse every document before writing anything, so a message is booked whole or not at all.
        parsed = [parse_document(self.config["parserSocket"], pdf) for pdf in documents]
        confirmations = [c for c in parsed if c is not None]
        if not confirmations:
            raise unprocessable("no confirmation among the attachments")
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

    def reply(self, raw: bytes) -> str:
        """The SMTP reply to the DATA command."""
        try:
            self.handle(raw)
            return ACCEPTED
        except Rejected as error:
            log.info("rejected: %s", error.reason)
            return error.reply
        except SureUnavailable as error:
            log.warning("deferred: %s", error)
            return DEFERRED
        except Exception as error:  # noqa: BLE001 - unknown failures are retried, not bounced
            log.error("deferred: unexpected %s", error.__class__.__name__)
            return DEFERRED


class Handler:
    """aiosmtpd hooks: one recipient, then the whole message through Ingest."""

    def __init__(self, ingest: Ingest, recipient: str):
        self.ingest = ingest
        self.recipient = recipient.lower()

    async def handle_PROXY(self, server, session, envelope, proxy_data):  # noqa: N802 - aiosmtpd hook name
        return proxy_data.valid

    async def handle_RCPT(self, server, session, envelope, address, rcpt_options):  # noqa: N802
        if address.lower() != self.recipient:
            return "550 5.1.1 No such recipient"
        if envelope.rcpt_tos:
            return "452 4.5.3 Too many recipients"
        envelope.rcpt_tos.append(address)
        return "250 2.1.5 OK"

    async def handle_DATA(self, server, session, envelope):  # noqa: N802
        raw = envelope.original_content
        return await asyncio.get_running_loop().run_in_executor(None, self.ingest.reply, raw)


def tls_context(certificate: str, key: str) -> ssl.SSLContext:
    context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    context.minimum_version = ssl.TLSVersion.TLSv1_3
    context.load_cert_chain(certificate, key)
    return context


def smtp_factory(handler: Handler, config: dict, context: ssl.SSLContext | None):
    def factory() -> SMTP:
        return SMTP(
            handler,
            hostname=config["hostname"],
            ident="finance-ingest",
            tls_context=context,
            require_starttls=context is not None,
            data_size_limit=MAX_MESSAGE_BYTES,
            proxy_protocol_timeout=config.get("proxyProtocolTimeout"),
            timeout=120,
        )

    return factory


async def serve(config: dict, handler: Handler, context: ssl.SSLContext) -> None:
    loop = asyncio.get_running_loop()
    server = await loop.create_server(
        smtp_factory(handler, config, context), host=config["listenAddress"], port=config["port"]
    )
    log.info("listening on %s:%d", config["listenAddress"], config["port"])
    async with server:
        await server.serve_forever()


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    # aiosmtpd logs peers and commands at INFO; outcomes are logged by Ingest.
    logging.getLogger("mail.log").setLevel(logging.WARNING)
    config = json.loads(Path(os.environ["FINANCE_INGEST_CONFIG"]).read_text())
    credentials = Path(os.environ["CREDENTIALS_DIRECTORY"])
    api_key = (credentials / "sure-api-key").read_text().strip()
    recipient = (credentials / "recipient").read_text().strip()
    handler = Handler(Ingest(config, Sure(config["sureUrl"], api_key)), recipient)
    context = tls_context(str(credentials / "certificate"), str(credentials / "key"))
    asyncio.run(serve(config, handler, context))
