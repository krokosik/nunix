import itertools
from datetime import date
from decimal import Decimal
from zoneinfo import ZoneInfo

import pytest

from finance_ingest import splitsync
from finance_ingest.splitpro import to_decimal
from finance_ingest.splitsync import Expense, Sync
from finance_ingest.sure import SureUnavailable

ME, FRIEND = 1, 2
TODAY = date(2027, 3, 1)
CONFIG = {
    "since": "2027-01-01",
    "timeZone": "Europe/Warsaw",
    "accountPrefix": "SplitPro",
    "splitproPublicUrl": "https://split.example",
    "categoryMap": {"diningOut": "Restaurants"},
}


class FakeSure:
    """Sure's transactions, splits, accounts, categories and tags, kept in memory."""

    def __init__(self, accounts):
        self.account_list = accounts
        self.store = {}
        self.tag_list = []
        self.ids = (f"t{i}" for i in itertools.count())
        self.writes = []
        self.unsplittable = set()

    def add(self, account_id, day, amount, name="Card payment", currency="PLN", **extra):
        tx = {
            "id": next(self.ids),
            "account_id": account_id,
            "date": day,
            "amount": Decimal(amount),
            "currency": currency,
            "name": name,
            "notes": None,
            "external_id": None,
            "source": None,
            "category_id": None,
            "tag_ids": [],
            "excluded": False,
            "parent": None,
            **extra,
        }
        self.store[tx["id"]] = tx
        return tx["id"]

    def children(self, tx_id):
        return [t for t in self.store.values() if t["parent"] == tx_id]

    def render(self, tx):
        return {
            "id": tx["id"],
            "date": tx["date"],
            "amount_decimal": str(tx["amount"]),
            "currency": tx["currency"],
            "name": tx["name"],
            "notes": tx["notes"],
            "external_id": tx["external_id"],
            "source": tx["source"],
            "excluded": tx["excluded"],
            "split_parent": bool(self.children(tx["id"])),
            "transfer": None,
            "category": {"id": tx["category_id"]} if tx["category_id"] else None,
            "tags": [t for t in self.tag_list if t["id"] in tx["tag_ids"]],
        }

    def accounts(self):
        return self.account_list

    def categories(self):
        return [{"id": "c-rest", "name": "Restaurants"}, {"id": "c-food", "name": "Food"}]

    def tags(self):
        return self.tag_list

    def create_tag(self, name):
        self.writes.append(("create_tag", name))
        tag = {"id": f"tag-{name}", "name": name}
        self.tag_list.append(tag)
        return tag

    def transactions(self, account_ids, search=None, start_date=None, end_date=None):
        found = [
            t
            for t in self.store.values()
            if t["account_id"] in account_ids
            and (search is None or search in (t["notes"] or ""))
            and (start_date is None or t["date"] >= start_date)
            and (end_date is None or t["date"] <= end_date)
        ]
        return [self.render(t) for t in found]

    def create_transaction(self, account_id, date, amount, currency, name, notes, external_id, source, tag_ids, category_id=None):
        self.writes.append(("create", external_id))
        tx_id = self.add(account_id, date, amount, name, currency, notes=notes, external_id=external_id,
                         source=source, tag_ids=tag_ids, category_id=category_id)
        return self.render(self.store[tx_id])

    def update_transaction(self, tx_id, **fields):
        self.writes.append(("update", tx_id, tuple(fields)))
        tx = self.store[tx_id]
        if "notes" in fields:
            tx["notes"] = fields["notes"]
        if "tag_ids" in fields:
            tx["tag_ids"] = fields["tag_ids"]
        return self.render(tx)

    def delete_transaction(self, tx_id):
        self.writes.append(("delete", tx_id))
        for child in self.children(tx_id):
            del self.store[child["id"]]
        del self.store[tx_id]

    def split(self, tx_id):
        return {"children": [self.render(c) for c in self.children(tx_id)]}

    def create_split(self, tx_id, parts):
        self.writes.append(("split", tx_id))
        if tx_id in self.unsplittable:
            raise SureUnavailable("POST transactions: HTTP 422", 422)
        parent = self.store[tx_id]
        assert not self.children(tx_id)
        assert sum(Decimal(p["amount"]) for p in parts) == parent["amount"]
        for part in parts:
            self.add(parent["account_id"], parent["date"], part["amount"], part["name"], parent["currency"],
                     parent=tx_id, excluded=part.get("excluded", False), category_id=part.get("category_id"))
        parent["excluded"] = True
        return self.split(tx_id)

    def update_split(self, tx_id, parts):
        for child in self.children(tx_id):
            del self.store[child["id"]]
        self.create_split(tx_id, parts)

    def delete_split(self, tx_id):
        self.writes.append(("unsplit", tx_id))
        for child in self.children(tx_id):
            del self.store[child["id"]]
        self.store[tx_id]["excluded"] = False

    # Helpers for assertions.

    def ledger(self, account_id):
        return [t for t in self.store.values() if t["account_id"] == account_id and t["source"] == "splitpro"]

    def parts(self, tx_id):
        return sorted((str(c["amount"]), c["excluded"], c["category_id"]) for c in self.children(tx_id))


class FakeSplitPro:
    def __init__(self):
        self.rows = []

    def me(self):
        return {"id": ME}

    def expenses(self):
        return iter(self.rows)

    def add(self, id_, amount, net, paid_by=ME, currency="PLN", day="2027-02-10T12:00:00.000Z",
            split_type="EQUAL", category="diningOut", name="Dinner", deleted=False):
        self.rows = [r for r in self.rows if r["expense"]["id"] != id_]
        self.rows.append(
            {
                "userId": ME,
                "amount": net,
                "expenseId": id_,
                "expense": {
                    "id": id_,
                    "name": name,
                    "currency": currency,
                    "amount": amount,
                    "paidBy": paid_by,
                    "splitType": split_type,
                    "category": category,
                    "expenseDate": day,
                    "deletedAt": "2027-02-20T00:00:00.000Z" if deleted else None,
                },
            }
        )


ACCOUNTS = [
    {"id": "bank", "name": "mBank", "currency": "PLN", "account_type": "depository", "status": "active"},
    {"id": "sp-pln", "name": "SplitPro", "currency": "PLN", "account_type": "depository", "status": "active"},
    {"id": "sp-eur", "name": "SplitPro EUR", "currency": "EUR", "account_type": "depository", "status": "active"},
]


@pytest.fixture
def world():
    return FakeSplitPro(), FakeSure([dict(a) for a in ACCOUNTS])


def run(world, today=TODAY, **config):
    splitpro, sure = world
    return Sync({**CONFIG, **config}, splitpro, sure, today=today).run()


def test_expense_row_uses_currency_digits_and_local_date():
    row = {"amount": -1500, "expense": {"id": "e", "name": "n", "currency": "HUF", "amount": 3000,
           "paidBy": FRIEND, "splitType": "EQUAL", "category": "general",
           "expenseDate": "2027-01-31T23:30:00.000Z", "deletedAt": None}}
    e = Expense.from_row(row, ME, ZoneInfo("Europe/Warsaw"))
    assert (e.total, e.net, e.day, e.counts) == (Decimal(3000), Decimal(-1500), date(2027, 2, 1), True)
    assert to_decimal(1234, "PLN") == Decimal("12.34") and to_decimal(1234, "KWD") == Decimal("1.234")


def test_friend_paid_books_my_share_as_spending(world):
    splitpro, sure = world
    splitpro.add("e1", 9000, -3000, paid_by=FRIEND)
    assert run(world) == 0
    [entry] = sure.ledger("sp-pln")
    assert (entry["amount"], entry["category_id"], entry["external_id"]) == (Decimal("30.00"), "c-rest", "e1")
    assert not sure.children(entry["id"])
    assert "https://split.example/expenses/e1" in entry["notes"]


def test_i_paid_splits_the_bank_transaction(world):
    splitpro, sure = world
    bank = sure.add("bank", "2027-02-11", "100.00", category_id="c-food")
    sure.add("bank", "2027-02-11", "99.00")
    splitpro.add("e1", 10000, 7500)
    assert run(world) == 0
    assert sure.parts(bank) == [("25.00", False, "c-rest"), ("75.00", True, None)]
    assert "ref:splitpro:e1 " in sure.store[bank]["notes"]
    [entry] = sure.ledger("sp-pln")
    assert entry["amount"] == Decimal("-75.00")
    assert sure.parts(entry["id"]) == [("-75.00", True, None)]


def test_second_run_writes_nothing(world):
    splitpro, sure = world
    sure.add("bank", "2027-02-10", "100.00")
    splitpro.add("e1", 10000, 7500)
    splitpro.add("e2", 4000, -2000, paid_by=FRIEND)
    run(world)
    sure.writes.clear()
    assert run(world) == 0
    assert sure.writes == []


def test_changed_share_resplits_and_rewrites_the_entry(world):
    splitpro, sure = world
    bank = sure.add("bank", "2027-02-10", "100.00")
    splitpro.add("e1", 10000, 7500)
    run(world)
    splitpro.add("e1", 10000, 5000)
    assert run(world) == 0
    assert sure.parts(bank) == [("50.00", False, "c-rest"), ("50.00", True, None)]
    [entry] = sure.ledger("sp-pln")
    assert entry["amount"] == Decimal("-50.00")


def test_changed_total_releases_the_old_bank_transaction(world):
    splitpro, sure = world
    old = sure.add("bank", "2027-02-10", "100.00")
    new = sure.add("bank", "2027-02-10", "120.00")
    splitpro.add("e1", 10000, 7500)
    run(world)
    splitpro.add("e1", 12000, 9500)
    assert run(world) == 0
    assert not sure.children(old) and not sure.store[old]["notes"]
    assert sure.parts(new) == [("25.00", False, "c-rest"), ("95.00", True, None)]


def test_deleted_expense_is_undone(world):
    splitpro, sure = world
    bank = sure.add("bank", "2027-02-10", "100.00", notes="mine")
    splitpro.add("e1", 10000, 7500)
    run(world)
    splitpro.add("e1", 10000, 7500, deleted=True)
    assert run(world) == 0
    assert not sure.children(bank)
    assert sure.store[bank]["notes"] == "mine"
    assert sure.ledger("sp-pln") == []


def test_settlement_received_excludes_the_bank_inflow(world):
    splitpro, sure = world
    bank = sure.add("bank", "2027-02-12", "-75.00")
    splitpro.add("s1", 7500, -7500, paid_by=FRIEND, split_type="SETTLEMENT")
    assert run(world) == 0
    assert sure.parts(bank) == [("-75.00", True, None)]
    [entry] = sure.ledger("sp-pln")
    assert sure.parts(entry["id"]) == [("75.00", True, None)]


def test_conversion_moves_the_balance_between_currencies(world):
    splitpro, sure = world
    splitpro.add("c1", 2000, -2000, paid_by=FRIEND, currency="EUR", split_type="CURRENCY_CONVERSION")
    splitpro.add("c2", 8600, 8600, currency="PLN", split_type="CURRENCY_CONVERSION")
    assert run(world) == 0
    [eur] = sure.ledger("sp-eur")
    [pln] = sure.ledger("sp-pln")
    assert sure.parts(eur["id"]) == [("20.00", True, None)]
    assert sure.parts(pln["id"]) == [("-86.00", True, None)]


def test_currency_without_account_fails_but_books_the_rest(world):
    splitpro, sure = world
    splitpro.add("e1", 3000, -1000, paid_by=FRIEND, currency="CZK")
    splitpro.add("e2", 3000, -1000, paid_by=FRIEND)
    assert run(world) == 1
    assert len(sure.ledger("sp-pln")) == 1


def test_unmatched_payment_is_tagged_after_the_window(world):
    splitpro, sure = world
    splitpro.add("e1", 10000, 7500)
    assert run(world, today=date(2027, 2, 20)) == 0
    [entry] = sure.ledger("sp-pln")
    assert entry["tag_ids"] == []
    assert run(world, today=date(2027, 4, 1)) == 0
    [entry] = sure.ledger("sp-pln")
    assert entry["tag_ids"] == ["tag-splitpro-unmatched"]


def test_foreign_payment_is_tagged_at_once(world):
    splitpro, sure = world
    splitpro.add("e1", 4000, 2000, currency="EUR")
    assert run(world) == 0
    [entry] = sure.ledger("sp-eur")
    assert entry["tag_ids"] == ["tag-splitpro-unmatched"]


def test_equally_near_candidates_are_left_alone(world):
    splitpro, sure = world
    a = sure.add("bank", "2027-02-09", "100.00")
    b = sure.add("bank", "2027-02-11", "100.00")
    splitpro.add("e1", 10000, 7500)
    assert run(world) == 0
    assert not sure.children(a) and not sure.children(b)


def test_pending_bank_transaction_is_split_later(world):
    splitpro, sure = world
    bank = sure.add("bank", "2027-02-10", "100.00")
    sure.unsplittable.add(bank)
    splitpro.add("e1", 10000, 7500)
    assert run(world) == 0
    assert not sure.children(bank) and "ref:splitpro:e1" in sure.store[bank]["notes"]
    sure.unsplittable.clear()
    assert run(world) == 0
    assert sure.parts(bank) == [("25.00", False, "c-rest"), ("75.00", True, None)]


def test_expenses_before_since_become_an_opening_balance(world):
    splitpro, sure = world
    bank = sure.add("bank", "2026-12-10", "100.00")
    splitpro.add("old1", 10000, 7500, day="2026-12-10T12:00:00Z")
    splitpro.add("old2", 4000, -2000, paid_by=FRIEND, day="2026-12-11T12:00:00Z")
    assert run(world) == 0
    assert not sure.children(bank)
    [entry] = sure.ledger("sp-pln")
    assert (entry["external_id"], entry["amount"], entry["date"]) == ("opening-PLN", Decimal("-55.00"), "2027-01-01")


def test_manual_change_in_the_account_is_reported(world):
    splitpro, sure = world
    splitpro.add("e1", 9000, -3000, paid_by=FRIEND)
    run(world)
    sure.add("sp-pln", "2027-02-15", "5.00")
    assert run(world) == 1


def test_configured_bank_accounts_limit_matching(world):
    splitpro, sure = world
    bank = sure.add("bank", "2027-02-10", "100.00")
    splitpro.add("e1", 10000, 7500)
    assert run(world, bankAccounts=["Revolut"]) == 0
    assert not sure.children(bank)


def test_refs_round_trip():
    notes = splitsync.add_refs("mine", ["SplitPro: https://x/expenses/e1", "ref:splitpro:e1 abc"])
    assert splitsync.refs(notes) == {"e1": "abc"}
    assert splitsync.strip_refs(notes, "e1") == "mine"
