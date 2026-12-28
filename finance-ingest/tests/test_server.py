import smtplib
import socket
from email.message import EmailMessage

import pytest
from aiosmtpd.controller import Controller

from finance_ingest import mtfi, server

RECIPIENT = "ingest-0000@example.org"


def _message_with_pdf(name: str) -> EmailMessage:
    message = EmailMessage()
    message["From"] = "sender@example.com"
    message["To"] = RECIPIENT
    message["Subject"] = "Potwierdzenie"
    message.set_content("body")
    message.add_attachment(b"%PDF-1.4 fake", maintype="application", subtype="pdf", filename=name)
    return message


def test_finds_pdf_in_forwarded_message():
    outer = EmailMessage()
    outer.set_content("forwarded")
    outer.add_attachment(_message_with_pdf("1_NE_260102_01_0001.pdf"))
    assert server.pdf_attachments(outer.as_bytes()) == [b"%PDF-1.4 fake"]


def test_finds_octet_stream_pdf_by_name():
    message = EmailMessage()
    message.set_content("body")
    message.add_attachment(b"%PDF-1.4 fake", maintype="application", subtype="octet-stream", filename="X.PDF")
    assert server.pdf_attachments(message.as_bytes()) == [b"%PDF-1.4 fake"]


def test_trusted_domains_match_subdomains_only():
    assert server.is_trusted({"mbank.pl"}, ["mbank.pl"])
    assert server.is_trusted({"mail.mbank.pl"}, ["mbank.pl"])
    assert not server.is_trusted({"evilmbank.pl"}, ["mbank.pl"])
    assert not server.is_trusted(set(), ["mbank.pl"])


def test_unsigned_message_has_no_verified_domains():
    assert server.verified_dkim_domains(_message_with_pdf("a.pdf").as_bytes()) == set()


CONFIG = {"trustedDkimDomains": ["mbank.pl"], "parserSocket": "/nonexistent", "sureAccount": "mTFI"}


def test_oversized_pdf_is_rejected_before_parsing(monkeypatch):
    monkeypatch.setattr(server, "verified_dkim_domains", lambda raw: {"mbank.pl"})
    message = EmailMessage()
    message.set_content("body")
    big = b"%PDF" + b"0" * mtfi.MAX_PDF_BYTES
    message.add_attachment(big, maintype="application", subtype="pdf", filename="a.pdf")
    assert server.Ingest(CONFIG, sure=None).reply(message.as_bytes()).startswith("552 ")


def test_unreachable_parser_is_deferred(monkeypatch):
    monkeypatch.setattr(server, "verified_dkim_domains", lambda raw: {"mbank.pl"})
    assert server.Ingest(CONFIG, sure=None).reply(_message_with_pdf("a.pdf").as_bytes()) == server.DEFERRED


@pytest.fixture
def smtp():
    """A plaintext listener on localhost with the production hooks."""
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    handler = server.Handler(server.Ingest(CONFIG, sure=None), RECIPIENT)
    controller = Controller(handler, hostname="127.0.0.1", port=port)
    controller.factory = server.smtp_factory(handler, {"hostname": "test"}, None)
    controller.start()
    try:
        with smtplib.SMTP("127.0.0.1", port) as client:
            yield client
    finally:
        controller.stop()


def test_unknown_recipient_is_refused(smtp):
    with pytest.raises(smtplib.SMTPRecipientsRefused) as refused:
        smtp.sendmail("a@example.com", ["other@example.org"], b"Subject: x\r\n\r\nbody\r\n")
    assert refused.value.recipients["other@example.org"][0] == 550


def test_second_recipient_is_refused(smtp):
    smtp.ehlo()
    smtp.mail("a@example.com")
    assert smtp.rcpt(RECIPIENT)[0] == 250
    assert smtp.rcpt(RECIPIENT)[0] == 452


def test_unsigned_message_bounces(smtp):
    with pytest.raises(smtplib.SMTPDataError) as bounced:
        smtp.sendmail("a@example.com", [RECIPIENT], _message_with_pdf("a.pdf").as_bytes())
    assert bounced.value.smtp_code == 550


def test_setup_mode_logs_only_provider_links(monkeypatch, caplog):
    monkeypatch.setattr(server, "verified_dkim_domains", lambda raw: {"proton.me"})
    message = EmailMessage()
    message.set_content("Accept: https://account.proton.me/forward/abc?x=1&y=2 or https://evil.example/forward")
    message.add_alternative('<a href="https://account.proton.me/forward/abc?x=1&amp;y=2">Accept</a>', subtype="html")
    config = CONFIG | {"setupDkimDomains": ["proton.me"]}
    with caplog.at_level("INFO", logger="finance-ingest"):
        assert server.Ingest(config, sure=None).reply(message.as_bytes()) == server.ACCEPTED
    logged = [r.getMessage() for r in caplog.records if "link from" in r.getMessage()]
    assert logged == ["setup: link from ['proton.me']: https://account.proton.me/forward/abc?x=1&y=2"]


def test_provider_mail_is_rejected_without_setup_mode(monkeypatch):
    monkeypatch.setattr(server, "verified_dkim_domains", lambda raw: {"proton.me"})
    assert server.Ingest(CONFIG, sure=None).reply(_message_with_pdf("a.pdf").as_bytes()).startswith("550 5.7.1")
