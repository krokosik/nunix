from email.message import EmailMessage
from http import HTTPStatus

import pytest

from finance_ingest import mtfi, server


def _message_with_pdf(name: str) -> EmailMessage:
    message = EmailMessage()
    message["From"] = "sender@example.com"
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


def test_oversized_pdf_is_rejected_before_parsing(monkeypatch):
    monkeypatch.setattr(server, "verified_dkim_domains", lambda raw: {"mbank.pl"})
    message = EmailMessage()
    message.set_content("body")
    big = b"%PDF" + b"0" * mtfi.MAX_PDF_BYTES
    message.add_attachment(big, maintype="application", subtype="pdf", filename="a.pdf")
    config = {"trustedDkimDomains": ["mbank.pl"], "parserSocket": "/nonexistent", "sureAccount": "mTFI"}
    with pytest.raises(server.Rejected) as rejected:
        server.Ingest(config, sure=None).handle(message.as_bytes())
    assert rejected.value.status == HTTPStatus.REQUEST_ENTITY_TOO_LARGE
