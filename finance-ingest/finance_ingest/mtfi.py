"""mTFI purchase confirmations (POTWIERDZENIE ZAWARCIA TRANSAKCJI NABYCIA).

mBank sends one PDF per order, encrypted with the account holder's PESEL as the
user password. Only the bilingual field labels are matched; the address block
and fund descriptions are never read.
"""

import io
import re
from dataclasses import asdict, dataclass
from datetime import date, datetime
from decimal import Decimal

from pypdf import PasswordType, PdfReader


# Real confirmations are about 100 KiB.
MAX_PDF_BYTES = 5 * 1024 * 1024


class ParseError(ValueError):
    """The document is not a confirmation this parser understands."""


class NotEncrypted(ParseError):
    """An unencrypted PDF, such as a fund document sent along: never a confirmation."""


@dataclass(frozen=True)
class Confirmation:
    document_id: str
    register: str
    fund: str
    valuation_date: date
    nav: Decimal
    units: Decimal
    amount: Decimal
    fee: Decimal
    currency: str
    previous_units: Decimal
    new_units: Decimal
    previous_value: Decimal
    new_value: Decimal

    def to_json(self) -> dict:
        return {k: str(v) if isinstance(v, (Decimal, date)) else v for k, v in asdict(self).items()}

    @classmethod
    def from_json(cls, data: dict) -> "Confirmation":
        decimals = {
            "nav",
            "units",
            "amount",
            "fee",
            "previous_units",
            "new_units",
            "previous_value",
            "new_value",
        }
        values = {
            k: Decimal(v) if k in decimals else date.fromisoformat(v) if k == "valuation_date" else v
            for k, v in data.items()
        }
        return cls(**values)


NUMBER = r"(\d{1,3}(?:[ \u00a0]\d{3})*,\d+)"
MONEY = NUMBER + r" (PLN|EUR|USD)"


def _number(text: str) -> Decimal:
    return Decimal(re.sub(r"[ \u00a0]", "", text).replace(",", "."))


def _field(text: str, pattern: str) -> re.Match:
    match = re.search(pattern, text, re.MULTILINE)
    if match is None:
        raise ParseError(f"missing field: {pattern.split(':')[0]}")
    return match


def decrypt_text(pdf: bytes, password: str) -> str:
    """Return the layout text of an encrypted confirmation.

    Unencrypted PDFs are refused: a genuine confirmation is always encrypted with
    the PESEL, which is part of what authenticates it.
    """
    reader = PdfReader(io.BytesIO(pdf))
    if not reader.is_encrypted:
        raise NotEncrypted("document is not encrypted")
    if reader.decrypt(password) == PasswordType.NOT_DECRYPTED:
        raise ParseError("document does not open with the configured password")
    if len(reader.pages) != 1:
        raise ParseError("unexpected page count")
    return reader.pages[0].extract_text(extraction_mode="layout")


def parse(text: str) -> Confirmation:
    if "POTWIERDZENIE ZAWARCIA TRANSAKCJI NABYCIA" not in text:
        raise ParseError("not a purchase confirmation")
    if _field(text, r"^Rodzaj transakcji:\s+(\S+)").group(1) != "NABYCIE":
        raise ParseError("unsupported transaction type")

    fund_lines = re.search(
        r"^Nazwa\s+(.+)\n^Funduszu/Subfunduszu/\s+(.*)\n^Kategoria:[ \t]*(.*)$",
        text,
        re.MULTILINE,
    )
    if fund_lines is None:
        raise ParseError("missing field: fund name")
    fund = " ".join(part.strip() for part in fund_lines.groups() if part.strip())

    nav, currency = _field(text, r"^Cena netto \(WANJU\):\s+" + MONEY).groups()
    amount, amount_currency = _field(text, r"^Kwota:\s+" + MONEY).groups()
    fee, fee_currency = _field(text, r"Opłata manipulacyjna:\s+" + MONEY).groups()
    if {amount_currency, fee_currency} != {currency}:
        raise ParseError("mixed currencies")

    confirmation = Confirmation(
        document_id=_field(text, r"^\s+(\d+_[A-Z]{2}_\d{6}_\d{2}_\d{4})\s*$").group(1),
        register=_field(text, r"^Numer rejestru:\s+(\d{3}-\d{3}-\d{3})\s*$").group(1),
        fund=fund,
        valuation_date=datetime.strptime(
            _field(text, r"^Data wyceny:\s+(\d{2}\.\d{2}\.\d{4})").group(1), "%d.%m.%Y"
        ).date(),
        nav=_number(nav),
        units=_number(_field(text, r"Liczba jednostek:\s+" + NUMBER).group(1)),
        amount=_number(amount),
        fee=_number(fee),
        currency=currency,
        previous_units=_number(_field(text, r"^Poprzednie saldo jednostek:\s+" + NUMBER).group(1)),
        new_units=_number(_field(text, r"Nowe saldo jednostek:\s+" + NUMBER).group(1)),
        previous_value=_number(_field(text, r"^Poprzednia wartość rejestru:\s+" + MONEY).group(1)),
        new_value=_number(_field(text, r"Nowa wartość rejestru:\s+" + MONEY).group(1)),
    )
    _check(confirmation)
    return confirmation


def _check(c: Confirmation) -> None:
    """Cross-check the numbers, so that a layout change fails loudly instead of booking garbage."""
    if c.units <= 0 or c.nav <= 0 or c.amount <= 0:
        raise ParseError("non-positive quantity, price or amount")
    if c.previous_units + c.units != c.new_units:
        raise ParseError("unit balances do not add up")
    if c.previous_value + c.amount != c.new_value:
        raise ParseError("register values do not add up")
    # NAV is rounded to 0.01 and units to 0.0001, so allow both roundings.
    tolerance = c.units * Decimal("0.005") + c.nav * Decimal("0.00005") + Decimal("0.01")
    if abs(c.units * c.nav - (c.amount - c.fee)) > tolerance:
        raise ParseError("amount does not match units times price")
