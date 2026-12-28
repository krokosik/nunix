"""Book parsed confirmations as trades in Sure.

Sure is the only state. Every trade the ingest creates carries `mtfi-*` lines in
its notes: the document number makes a repeated message a no-op, and the unit
balances let each run rebuild the register's history. No local database exists.

Sure's API cannot set notes when it creates a trade, so a trade exists unmarked
between the create and the following update. A failure in between (a lost
response, a stopped receiver) leaves it unmarked. The next delivery adopts such
a trade instead of creating a second one: an unmarked trade with the same
ticker, date and units is the same purchase.
"""

import hashlib
import logging
from datetime import date, timedelta
from decimal import Decimal

from .mtfi import Confirmation
from .sure import Sure, SureUnavailable

log = logging.getLogger(__name__)

PRICE = Decimal("0.0000000001")


def ticker(fund: str) -> str:
    """An offline ticker derived from the fund's public name.

    It holds no account data, because Sure sends a new ticker to its price
    providers as a search, and it is unlikely to match a listed symbol.
    """
    return "MTFI-" + hashlib.sha256(fund.encode()).hexdigest()[:8].upper()


def read_notes(trade: dict) -> dict[str, str]:
    fields = {}
    for line in (trade.get("notes") or "").splitlines():
        key, sep, value = line.partition(": ")
        if sep and key.startswith("mtfi-"):
            fields[key] = value.strip()
    return fields


def confirmation_notes(c: Confirmation) -> str:
    return "\n".join(
        [
            f"mtfi-document: {c.document_id}",
            f"mtfi-register: {c.register}",
            f"mtfi-units: {c.previous_units} -> {c.new_units}",
            f"mtfi-value: {c.previous_value} -> {c.new_value}",
            f"mtfi-nav: {c.nav} {c.currency}",
        ]
    )


def _matches(trade: dict, ticker_: str, day: str, qty: str) -> bool:
    return (
        not read_notes(trade)
        and (trade.get("security") or {}).get("ticker") == ticker_
        and trade.get("date") == day
        and Decimal(str(trade.get("qty"))) == Decimal(qty)
    )


def _create_or_adopt(
    sure: Sure, account_id: str, trades: list[dict], expected_ticker: str, name: str, notes: str, **trade
) -> dict:
    """Create a marked trade, or mark the unmarked one a failed earlier attempt left behind."""
    orphan = next((t for t in trades if _matches(t, expected_ticker, trade["date"], trade["qty"])), None)
    if orphan is not None:
        trades.remove(orphan)
        trade_id = orphan["id"]
    else:
        created = sure.create_trade(account_id=account_id, type="buy", **trade)
        trade_id = created["id"]
        if (created.get("security") or {}).get("ticker") != expected_ticker:
            # Unmarked and under another ticker, so no retry would adopt it: remove it now.
            try:
                sure.delete_trade(trade_id)
            except SureUnavailable:
                log.error("a trade booked under an unexpected security could not be removed")
            raise SureUnavailable("the trade resolved to a different security")
    # If this fails, the trade stays unmarked and the next delivery adopts it.
    marked = sure.update_trade(trade_id, name=name, notes=notes)
    trades.append(marked)
    return marked


def book(sure: Sure, account_name: str, confirmations: list[Confirmation]) -> dict:
    account_id = sure.account_id(account_name)
    trades = sure.trades(account_id)
    known = {read_notes(t).get("mtfi-document") for t in trades}
    booked = 0

    for c in sorted(confirmations, key=lambda c: (c.valuation_date, c.previous_units)):
        if c.document_id in known:
            continue
        symbol = ticker(c.fund)
        _create_or_adopt(
            sure,
            account_id,
            trades,
            symbol,
            name=c.fund,
            notes=confirmation_notes(c),
            date=c.valuation_date.isoformat(),
            qty=str(c.units),
            price=str(((c.amount - c.fee) / c.units).quantize(PRICE)),
            fee=str(c.fee),
            currency=c.currency,
            manual_ticker=symbol,
        )
        known.add(c.document_id)
        booked += 1

    # Every delivery posts the NAV of all its confirmations, booked now or before: Sure
    # upserts prices by date, so a price lost to an earlier failure arrives on retry.
    securities = {read_notes(t).get("mtfi-document"): t["security"]["id"] for t in trades}
    prices: dict[str, list[dict]] = {}
    for c in confirmations:
        row = {"date": c.valuation_date.isoformat(), "price": str(c.nav), "currency": c.currency}
        prices.setdefault(securities[c.document_id], []).append(row)
    for security_id, rows in prices.items():
        sure.add_prices(security_id, rows)

    gaps = 0
    for register in sorted({c.register for c in confirmations}):
        gaps += _reconcile(sure, account_id, register, trades)
    return {"booked": booked, "gaps": gaps}


def _reconcile(sure: Sure, account_id: str, register: str, trades: list[dict]) -> int:
    """Keep the opening position equal to the balance before the earliest known
    confirmation, and count the confirmations missing from the chain."""
    documents = []
    opening = None
    for trade in trades:
        notes = read_notes(trade)
        if notes.get("mtfi-register") != register:
            continue
        if "mtfi-opening" in notes:
            opening = (trade, notes)
        elif "mtfi-document" in notes:
            previous_units, new_units = (Decimal(v) for v in notes["mtfi-units"].split(" -> "))
            previous_value = Decimal(notes["mtfi-value"].split(" -> ")[0])
            documents.append((trade["date"], previous_units, new_units, previous_value, notes, trade))
    if not documents:
        return 0
    documents.sort(key=lambda d: (d[0], d[1]))

    gaps = sum(1 for a, b in zip(documents, documents[1:]) if a[2] != b[1])
    if gaps:
        log.warning("%d confirmation(s) missing from the chain of a register", gaps)

    day, units, _, value, notes, first = documents[0]
    if opening and opening[1].get("mtfi-from") == notes["mtfi-document"]:
        return gaps
    if units == 0:
        if opening:
            sure.delete_trade(opening[0]["id"])
        return gaps

    fields = {
        "date": (date.fromisoformat(day) - timedelta(days=1)).isoformat(),
        "qty": str(units),
        "price": str((value / units).quantize(PRICE)),
    }
    opening_notes = "\n".join(
        [
            f"mtfi-opening: {register}",
            f"mtfi-register: {register}",
            f"mtfi-from: {notes['mtfi-document']}",
        ]
    )
    if opening:
        sure.update_trade(opening[0]["id"], type="buy", notes=opening_notes, **fields)
    else:
        _create_or_adopt(
            sure,
            account_id,
            trades,
            first["security"]["ticker"],
            name=f"{first['name']} (opening balance)",
            notes=opening_notes,
            security_id=first["security"]["id"],
            fee="0",
            currency=first["currency"],
            **fields,
        )
    return gaps
