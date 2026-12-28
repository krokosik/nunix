import itertools
from datetime import date
from decimal import Decimal

import pytest

from finance_ingest import book
from finance_ingest.mtfi import Confirmation
from finance_ingest.sure import SureUnavailable

FUND = "PRZYKLADOWY FUNDUSZ/SUBFUNDUSZ TESTOWY/A"


class FakeSure:
    """The subset of Sure's trades API that book() uses, kept in memory.

    `fail` names calls that raise once, like a lost response: "create" fails
    after the trade is stored, the others before they change anything.
    """

    def __init__(self, resolve_to=None, fail=()):
        self.store = {}
        self.prices = {}
        self.ids = (str(i) for i in itertools.count())
        self.resolve_to = resolve_to
        self.fail = set(fail)

    def _maybe_fail(self, call):
        if call in self.fail:
            self.fail.remove(call)
            raise SureUnavailable(f"{call}: simulated failure")

    def account_id(self, name):
        assert name == "mTFI"
        return "account"

    def trades(self, account_id):
        assert account_id == "account"
        return [dict(t) for t in self.store.values()]

    def create_trade(self, account_id, type, date, qty, price, fee, currency, manual_ticker=None, security_id=None):
        assert type == "buy"
        ticker = self.resolve_to or manual_ticker or security_id
        trade_id = next(self.ids)
        self.store[trade_id] = {
            "id": trade_id,
            "date": date,
            "qty": qty,
            "price": price,
            "currency": currency,
            "name": None,
            "notes": None,
            "security": {"id": ticker, "ticker": ticker},
        }
        self._maybe_fail("create")
        return dict(self.store[trade_id])

    def update_trade(self, trade_id, type=None, **fields):
        self._maybe_fail("update")
        self.store[trade_id].update(fields)
        return dict(self.store[trade_id])

    def delete_trade(self, trade_id):
        self._maybe_fail("delete")
        del self.store[trade_id]

    def add_prices(self, security_id, prices):
        self._maybe_fail("prices")
        # Sure upserts by date.
        for p in prices:
            self.prices[(security_id, p["date"])] = p["price"]


@pytest.fixture
def sure():
    return FakeSure()


def confirmation(document, previous, units, day=2, amount="500.00"):
    previous, units = Decimal(previous), Decimal(units)
    return Confirmation(
        document_id=document,
        register="999-000-111",
        fund=FUND,
        valuation_date=date(2026, 1, day),
        nav=Decimal("127.59"),
        units=units,
        amount=Decimal(amount),
        fee=Decimal("0.00"),
        currency="PLN",
        previous_units=previous,
        new_units=previous + units,
        previous_value=previous * 100,
        new_value=previous * 100 + Decimal(amount),
    )


def stored(sure):
    return list(sure.store.values())


def opening(sure):
    [trade] = [t for t in stored(sure) if "mtfi-opening" in book.read_notes(t)]
    return trade


def test_books_trade_with_exact_cost_and_nav(sure):
    result = book.book(sure, "mTFI", [confirmation("A", "336.9946", "7.8376", amount="1000.00")])
    assert result == {"booked": 1, "gaps": 0}
    [trade] = [t for t in stored(sure) if "mtfi-document" in book.read_notes(t)]
    assert Decimal(trade["qty"]) * Decimal(trade["price"]) == pytest.approx(Decimal("1000.00"), abs=Decimal("0.0001"))
    assert trade["security"]["ticker"] == book.ticker(FUND)
    assert "999" not in book.ticker(FUND)
    assert sure.prices == {(book.ticker(FUND), "2026-01-02"): "127.59"}
    assert Decimal(opening(sure)["qty"]) == Decimal("336.9946")
    assert opening(sure)["date"] == "2026-01-01"


def test_repeated_message_is_a_no_op(sure):
    c = confirmation("A", "10", "1")
    book.book(sure, "mTFI", [c])
    before = stored(sure)
    assert book.book(sure, "mTFI", [c]) == {"booked": 0, "gaps": 0}
    assert stored(sure) == before


def test_out_of_order_arrival_moves_the_opening(sure):
    later, earlier = confirmation("B", "11", "1"), confirmation("A", "10", "1")
    book.book(sure, "mTFI", [later])
    assert Decimal(opening(sure)["qty"]) == 11
    assert book.book(sure, "mTFI", [earlier]) == {"booked": 1, "gaps": 0}
    assert Decimal(opening(sure)["qty"]) == 10
    total = sum(Decimal(t["qty"]) for t in stored(sure))
    assert total == 12


def test_missing_confirmation_is_counted(sure):
    result = book.book(sure, "mTFI", [confirmation("A", "10", "1"), confirmation("C", "12", "1", day=3)])
    assert result == {"booked": 2, "gaps": 1}


def test_first_purchase_needs_no_opening(sure):
    book.book(sure, "mTFI", [confirmation("A", "0", "1")])
    assert all("mtfi-opening" not in book.read_notes(t) for t in stored(sure))


def test_wrong_security_is_rolled_back():
    fake = FakeSure(resolve_to="AAPL")
    with pytest.raises(SureUnavailable):
        book.book(fake, "mTFI", [confirmation("A", "10", "1")])
    assert stored(fake) == []


def marked_documents(sure):
    documents = (book.read_notes(t).get("mtfi-document") for t in stored(sure) if book.read_notes(t))
    return sorted(documents, key=lambda d: (d is None, d or ""))


@pytest.mark.parametrize("failure", ["create", "update"])
def test_retry_after_interrupted_booking_adopts_the_unmarked_trade(failure):
    fake = FakeSure(fail={failure})
    message = [confirmation("A", "10", "1")]
    with pytest.raises(SureUnavailable):
        book.book(fake, "mTFI", message)
    assert book.book(fake, "mTFI", message)["booked"] == 1
    assert len(stored(fake)) == 2  # the purchase and the opening position, nothing doubled
    assert marked_documents(fake) == ["A", None]
    assert all(book.read_notes(t) for t in stored(fake))


def test_retry_adopts_an_unmarked_opening_position():
    fake = FakeSure()
    message = [confirmation("A", "10", "1")]
    # The opening is the second trade created; fail when marking it.
    original = fake.update_trade
    calls = []

    def update_failing_second(trade_id, **fields):
        calls.append(trade_id)
        if len(calls) == 2:
            raise SureUnavailable("simulated")
        return original(trade_id, **fields)

    fake.update_trade = update_failing_second
    with pytest.raises(SureUnavailable):
        book.book(fake, "mTFI", message)
    assert book.book(fake, "mTFI", message) == {"booked": 0, "gaps": 0}
    assert len(stored(fake)) == 2
    assert Decimal(opening(fake)["qty"]) == 10


def test_identical_purchases_on_one_day_are_both_booked(sure):
    first, second = confirmation("A", "10", "1"), confirmation("B", "11", "1")
    book.book(sure, "mTFI", [first, second])
    assert marked_documents(sure) == ["A", "B", None]


def test_price_lost_to_a_failure_is_posted_on_retry():
    fake = FakeSure(fail={"prices"})
    message = [confirmation("A", "10", "1")]
    with pytest.raises(SureUnavailable):
        book.book(fake, "mTFI", message)
    assert fake.prices == {}
    assert book.book(fake, "mTFI", message)["booked"] == 0
    assert fake.prices == {(book.ticker(FUND), "2026-01-02"): "127.59"}


def test_wrong_security_left_behind_when_delete_fails():
    fake = FakeSure(resolve_to="AAPL", fail={"delete"})
    with pytest.raises(SureUnavailable):
        book.book(fake, "mTFI", [confirmation("A", "10", "1")])
    # Logged as an error for a person to remove; never adopted as the fund's trade.
    assert [t["security"]["ticker"] for t in stored(fake)] == ["AAPL"]


def test_notes_round_trip():
    c = confirmation("A", "10", "1")
    notes = book.read_notes({"notes": book.confirmation_notes(c)})
    assert notes["mtfi-document"] == "A"
    assert notes["mtfi-units"] == "10 -> 11"
