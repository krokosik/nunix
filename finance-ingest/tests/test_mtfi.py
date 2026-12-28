import io
from datetime import date
from decimal import Decimal

import pytest
from pypdf import PdfWriter

from finance_ingest import mtfi

# Made-up values in the layout of a real confirmation (pypdf layout mode).
SAMPLE = """\
Warszawa, dn. 04.01.2026
                                                                          JAN KOWALSKI
                                                                          UL PRZYKLADOWA 1
                                                                          00-001 WARSZAWA
                                                                          1_NE_260102_01_0001
                           POTWIERDZENIE ZAWARCIA TRANSAKCJI NABYCIA
                                    CONFIRMATION OF PURCHASE
Rodzaj transakcji:                 NABYCIE
Transaction type
Nazwa                              PRZYKLADOWY SPECJALISTYCZNY FUNDUSZ INWESTYCYJNY
Funduszu/Subfunduszu/              OTWARTY/PRZYKLADOWY SUBFUNDUSZ TESTOWY NA MIN.
Kategoria:                         ROK/A
Fund and Subfund's Name/Class
Typ rejestru:                      ZWYKŁY
Register Type
Numer rejestru:                    999-000-111
Register Number
Data wyceny:                       02.01.2026
Valuation Date
Cena netto (WANJU):                11,87 PLN           Liczba jednostek:                         168,4920
Price                                                   Units
Kwota:                             2 000,00 PLN         Opłata manipulacyjna:                     0,00 PLN
Amount                                                  Administrative fee
Poprzednie saldo jednostek:        1 000,0000           Nowe saldo jednostek:                     1 168,4920
Previous Balance                                        New Balance
Poprzednia wartość rejestru:       10 000,00 PLN        Nowa wartość rejestru:                    12 000,00 PLN
Former register value                                   Current register value
"""


def test_parse_sample():
    c = mtfi.parse(SAMPLE)
    assert c.document_id == "1_NE_260102_01_0001"
    assert c.register == "999-000-111"
    assert c.fund == (
        "PRZYKLADOWY SPECJALISTYCZNY FUNDUSZ INWESTYCYJNY OTWARTY/PRZYKLADOWY SUBFUNDUSZ TESTOWY NA MIN. ROK/A"
    )
    assert c.valuation_date == date(2026, 1, 2)
    assert (c.nav, c.units, c.amount, c.fee) == (
        Decimal("11.87"),
        Decimal("168.4920"),
        Decimal("2000.00"),
        Decimal("0.00"),
    )
    assert (c.previous_units, c.new_units) == (Decimal("1000.0000"), Decimal("1168.4920"))
    assert (c.previous_value, c.new_value) == (Decimal("10000.00"), Decimal("12000.00"))
    assert mtfi.Confirmation.from_json(c.to_json()) == c


@pytest.mark.parametrize(
    "old, new, reason",
    [
        ("1 168,4920", "1 168,4921", "unit balances"),
        ("12 000,00", "12 000,01", "register values"),
        ("11,87 PLN", "12,87 PLN", "units times price"),
        ("NABYCIE\n", "ODKUPIENIE\n", "unsupported transaction type"),
        ("Numer rejestru:", "Numer:", "missing field"),
    ],
)
def test_parse_rejects_inconsistent(old, new, reason):
    with pytest.raises(mtfi.ParseError, match=reason):
        mtfi.parse(SAMPLE.replace(old, new, 1))


def _blank_pdf(password: str | None) -> bytes:
    writer = PdfWriter()
    writer.add_blank_page(width=100, height=100)
    if password is not None:
        writer.encrypt(user_password=password, owner_password="owner", algorithm="RC4-128")
    out = io.BytesIO()
    writer.write(out)
    return out.getvalue()


def test_decrypt_requires_encryption():
    with pytest.raises(mtfi.NotEncrypted):
        mtfi.decrypt_text(_blank_pdf(None), "00000000000")


def test_decrypt_rejects_wrong_password():
    with pytest.raises(mtfi.ParseError, match="password"):
        mtfi.decrypt_text(_blank_pdf("00000000000"), "11111111111")


def test_decrypt_opens_with_password():
    assert mtfi.decrypt_text(_blank_pdf("00000000000"), "00000000000").strip() == ""
