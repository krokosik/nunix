"""Mirror SplitPro expenses into Sure.

One manual Sure account per currency, named with the configured prefix ("SplitPro",
"SplitPro EUR"), holds my balance with friends in that currency: positive means they
owe me. Each expense becomes one entry there, with the expense id as its external id:

- a friend paid: my share, as spending;
- I paid: what the others owe me, excluded from reports. The bank transaction that paid
  it is split into my share (spending) and the lent rest (excluded);
- a settlement: the balance change, excluded. Its bank transaction becomes one excluded part;
- a currency conversion: the balance change in each currency, excluded.

Sure cannot create an excluded transaction, so such an entry is created and then split
into a single excluded part.

Sure is the only state. Every entry the sync writes, and every bank transaction it splits,
carries a `ref:splitpro:<id> <fingerprint>` line in its notes. A changed fingerprint means
that the expense changed, so the entry is written again. Expenses dated before `since` are
summed into one opening balance entry per currency.
"""

import hashlib
import json
import logging
import os
import sys
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from decimal import Decimal
from pathlib import Path
from zoneinfo import ZoneInfo

from .splitpro import SplitPro, SplitProUnavailable, to_decimal
from .sure import Sure, SureUnavailable

log = logging.getLogger(__name__)

SOURCE = "splitpro"
REF = "ref:splitpro:"
LINK = "SplitPro: "
BANK_TYPES = {"depository", "credit_card"}
UNSPLITTABLE = 422


def amount_text(value: Decimal) -> str:
    return f"{value:f}"


def fingerprint(*fields) -> str:
    return hashlib.sha256("|".join(map(str, fields)).encode()).hexdigest()[:12]


def refs(notes: str | None) -> dict[str, str]:
    """The expense ids referenced in notes, with their fingerprints."""
    found = {}
    for line in (notes or "").splitlines():
        if line.startswith(REF):
            expense_id, _, value = line.removeprefix(REF).partition(" ")
            found[expense_id] = value.strip()
    return found


def strip_refs(notes: str | None, expense_id: str) -> str:
    lines = [
        line
        for line in (notes or "").splitlines()
        if not line.startswith(REF + expense_id)
        and not (line.startswith(LINK) and line.endswith("/expenses/" + expense_id))
    ]
    return "\n".join(lines).strip()


def add_refs(notes: str | None, lines: list[str]) -> str:
    kept = (notes or "").strip()
    return "\n".join(([kept, ""] if kept else []) + lines)


@dataclass(frozen=True)
class Expense:
    id: str
    name: str
    currency: str
    total: Decimal
    net: Decimal  # my balance from the expense: positive when the others owe it to me
    paid_by_me: bool
    kind: str  # expense, settlement or conversion
    category: str
    day: date
    deleted: bool

    @classmethod
    def from_row(cls, row: dict, me: int, tz: ZoneInfo) -> "Expense":
        expense = row["expense"]
        currency = expense["currency"]
        kinds = {"SETTLEMENT": "settlement", "CURRENCY_CONVERSION": "conversion"}
        moment = datetime.fromisoformat(expense["expenseDate"].replace("Z", "+00:00"))
        return cls(
            id=expense["id"],
            name=expense["name"],
            currency=currency,
            total=to_decimal(expense["amount"], currency),
            net=to_decimal(row["amount"], currency),
            paid_by_me=expense["paidBy"] == me,
            kind=kinds.get(expense["splitType"], "expense"),
            category=expense["category"],
            day=moment.astimezone(tz).date(),
            deleted=expense.get("deletedAt") is not None,
        )

    @property
    def counts(self) -> bool:
        """Whether its SplitPro entry is spending: my share of what a friend paid."""
        return self.kind == "expense" and not self.paid_by_me

    @property
    def bank_amount(self) -> Decimal | None:
        """The bank transaction it should match, in Sure's sign (positive: outflow), if any."""
        if self.kind == "expense" and self.paid_by_me:
            return self.total
        if self.kind == "settlement":
            return self.net
        return None


@dataclass(frozen=True)
class Entry:
    """An entry the sync wants in a SplitPro account."""

    external_id: str
    name: str
    day: date
    amount: Decimal  # Sure's sign: negative is an inflow, so a positive balance
    currency: str
    excluded: bool
    category_id: str | None = None
    link: str | None = None
    unmatched: bool = False

    @property
    def fingerprint(self) -> str:
        return fingerprint(
            f"{self.amount:.4f}", self.day, self.name, self.currency, self.excluded, self.category_id
        )

    @property
    def notes(self) -> str:
        lines = [LINK + self.link] if self.link else []
        return "\n".join(lines + [f"{REF}{self.external_id} {self.fingerprint}"])


def choose(candidates: list[dict], day: date) -> dict | None:
    """The candidate nearest to the day, unless another one is as near."""

    def distance(tx: dict) -> int:
        return abs((date.fromisoformat(tx["date"]) - day).days)

    ranked = sorted(candidates, key=distance)
    if len(ranked) == 1 or (len(ranked) > 1 and distance(ranked[0]) < distance(ranked[1])):
        return ranked[0]
    return None


class Sync:
    def __init__(self, config: dict, splitpro: SplitPro, sure: Sure, today: date | None = None):
        self.config = config
        self.splitpro = splitpro
        self.sure = sure
        self.tz = ZoneInfo(config.get("timeZone") or "UTC")
        self.today = today or datetime.now(self.tz).date()
        self.since = date.fromisoformat(config["since"])
        self.match_days = config.get("matchDays", 4)
        self.unmatched_after = timedelta(days=config.get("unmatchedAfterDays", 45))
        self.public_url = config["splitproPublicUrl"].rstrip("/")
        self.errors = 0

    def run(self) -> int:
        """Sync once. Returns the number of failed steps, which the next run retries."""
        me = self.splitpro.me()["id"]
        expenses = [Expense.from_row(row, me, self.tz) for row in self.splitpro.expenses()]
        live = [e for e in expenses if not e.deleted]
        current = {e.id: e for e in live if e.day >= self.since}

        accounts = self.sure.accounts()
        ledgers = self.ledger_accounts(accounts)
        banks = self.bank_accounts(accounts, ledgers)
        self.categories = {c["name"]: c["id"] for c in self.sure.categories()}

        unmatched = self.sync_banks(current, banks)
        self.sync_ledgers(live, current, ledgers, unmatched)
        self.reconcile(live, ledgers)
        return self.errors

    def fail(self, what: str, error: Exception) -> None:
        self.errors += 1
        log.error("failed: %s: %s", what, error)

    # ACCOUNTS

    def ledger_accounts(self, accounts: list[dict]) -> dict[str, dict]:
        """The SplitPro account of each currency."""
        prefix = self.config["accountPrefix"]
        by_currency = defaultdict(list)
        for account in accounts:
            if account["name"] == prefix or account["name"].startswith(prefix + " "):
                by_currency[account["currency"]].append(account)
        ledgers = {}
        for currency, found in by_currency.items():
            if len(found) > 1:
                self.fail(f"accounts in {currency}", RuntimeError(f"{len(found)} accounts named {prefix}"))
            else:
                ledgers[currency] = found[0]
        return ledgers

    def bank_accounts(self, accounts: list[dict], ledgers: dict[str, dict]) -> dict[str, list[str]]:
        """The ids of the accounts to match bank transactions in, by currency."""
        names = self.config.get("bankAccounts") or []
        ledger_ids = {a["id"] for a in ledgers.values()}
        for name in set(names) - {a["name"] for a in accounts}:
            log.warning("no bank account named %r", name)
        banks = defaultdict(list)
        for account in accounts:
            chosen = account["name"] in names if names else account.get("account_type") in BANK_TYPES
            usable = account.get("status") not in ("disabled", "pending_deletion")
            if chosen and usable and account["id"] not in ledger_ids:
                banks[account["currency"]].append(account["id"])
        return banks

    def category_id(self, expense: Expense) -> str | None:
        name = (self.config.get("categoryMap") or {}).get(expense.category)
        return self.categories.get(name) if name else None

    # BANK TRANSACTIONS

    def bank_parts(self, expense: Expense, parent: dict) -> list[dict]:
        amount = Decimal(parent["amount_decimal"])
        if expense.kind == "settlement":
            return [{"name": expense.name, "amount": amount_text(amount), "excluded": True}]
        share = amount - expense.net
        category = self.category_id(expense) or (parent.get("category") or {}).get("id")
        parts = []
        if share:
            parts.append({"name": expense.name, "amount": amount_text(share), "category_id": category})
        parts.append({"name": f"Lent: {expense.name}", "amount": amount_text(expense.net), "excluded": True})
        return [{k: v for k, v in part.items() if v is not None} for part in parts]

    def bank_fingerprint(self, expense: Expense) -> str:
        return fingerprint(expense.kind, expense.total, expense.net, expense.name, self.category_id(expense))

    def bank_refs(self, expense: Expense) -> list[str]:
        return [
            f"{LINK}{self.public_url}/expenses/{expense.id}",
            f"{REF}{expense.id} {self.bank_fingerprint(expense)}",
        ]

    def release(self, tx: dict, expense_id: str) -> None:
        if tx["split_parent"]:
            self.sure.delete_split(tx["id"])
        self.sure.update_transaction(tx["id"], notes=strip_refs(tx["notes"], expense_id))
        tx["split_parent"] = False
        tx["notes"] = strip_refs(tx["notes"], expense_id)
        log.info("released bank transaction %s from expense %s", tx["id"], expense_id)

    def split_bank(self, tx: dict, expense: Expense, resplit: bool) -> None:
        parts = self.bank_parts(expense, tx)
        try:
            if resplit:
                self.sure.update_split(tx["id"], parts)
            else:
                self.sure.create_split(tx["id"], parts)
        except SureUnavailable as error:
            if error.status != UNSPLITTABLE:
                raise
            # A pending transaction cannot be split yet; its reference stays, so the next run retries.
            log.info("bank transaction %s for expense %s cannot be split yet", tx["id"], expense.id)

    def sync_banks(self, current: dict[str, Expense], banks: dict[str, list[str]]) -> set[str]:
        """Split the bank transactions of my payments. Returns the expenses to flag as unmatched."""
        wanted = {i: e for i, e in current.items() if e.bank_amount is not None}
        bank_ids = [i for ids in banks.values() for i in ids]
        matched = set()

        for tx in self.sure.transactions(bank_ids, search=REF) if bank_ids else []:
            for expense_id, stored in refs(tx["notes"]).items():
                expense = wanted.get(expense_id)
                try:
                    if (
                        expense is None
                        or expense.currency != tx["currency"]
                        or Decimal(tx["amount_decimal"]) != expense.bank_amount
                    ):
                        self.release(tx, expense_id)
                        continue
                    if stored != self.bank_fingerprint(expense):
                        notes = add_refs(strip_refs(tx["notes"], expense_id), self.bank_refs(expense))
                        self.sure.update_transaction(tx["id"], notes=notes)
                        self.split_bank(tx, expense, resplit=tx["split_parent"])
                        log.info("updated bank transaction %s for expense %s", tx["id"], expense_id)
                    elif not tx["split_parent"]:
                        self.split_bank(tx, expense, resplit=False)
                    matched.add(expense_id)
                except SureUnavailable as error:
                    self.fail(f"bank transaction {tx['id']}", error)
                    matched.add(expense_id)

        horizon = self.today - self.unmatched_after
        open_ = [e for i, e in wanted.items() if i not in matched and e.day >= horizon]
        by_currency = defaultdict(list)
        for expense in open_:
            by_currency[expense.currency].append(expense)
        for currency, expenses in by_currency.items():
            if currency in banks:
                matched |= self.match(sorted(expenses, key=lambda e: e.day), banks[currency])

        return {
            i
            for i, e in wanted.items()
            if i not in matched and (e.day < horizon or e.currency not in banks)
        }

    def match(self, expenses: list[Expense], account_ids: list[str]) -> set[str]:
        start = expenses[0].day - timedelta(days=self.match_days)
        txs = self.sure.transactions(account_ids, start_date=start.isoformat(), end_date=self.today.isoformat())
        children = set()
        for tx in txs:
            if tx["split_parent"]:
                children |= {child["id"] for child in self.sure.split(tx["id"])["children"]}
        free = [
            tx
            for tx in txs
            if not tx["split_parent"]
            and tx["id"] not in children
            and not tx["excluded"]
            and tx.get("transfer") is None
            and not refs(tx["notes"])
        ]
        matched = set()
        for expense in expenses:
            candidates = [
                tx
                for tx in free
                if tx["currency"] == expense.currency
                and Decimal(tx["amount_decimal"]) == expense.bank_amount
                and abs((date.fromisoformat(tx["date"]) - expense.day).days) <= self.match_days
            ]
            tx = choose(candidates, expense.day)
            if tx is None:
                continue
            free.remove(tx)
            try:
                # The reference goes first: if the split fails, the next run finds it and retries.
                self.sure.update_transaction(tx["id"], notes=add_refs(tx["notes"], self.bank_refs(expense)))
                self.split_bank(tx, expense, resplit=False)
                log.info("matched bank transaction %s to expense %s", tx["id"], expense.id)
            except SureUnavailable as error:
                self.fail(f"bank transaction {tx['id']}", error)
            matched.add(expense.id)
        return matched

    # SPLITPRO ACCOUNTS

    def desired(self, live: list[Expense], current: dict[str, Expense], unmatched: set[str]):
        wanted = defaultdict(dict)
        for e in current.values():
            wanted[e.currency][e.id] = Entry(
                external_id=e.id,
                name=e.name,
                day=e.day,
                amount=-e.net,
                currency=e.currency,
                excluded=not e.counts,
                category_id=self.category_id(e) if e.counts else None,
                link=f"{self.public_url}/expenses/{e.id}",
                unmatched=e.id in unmatched,
            )
        opening = defaultdict(Decimal)
        for e in live:
            if e.day < self.since:
                opening[e.currency] -= e.net
        for currency, amount in opening.items():
            if amount:
                key = f"opening-{currency}"
                wanted[currency][key] = Entry(
                    key, "SplitPro opening balance", self.since, amount, currency, excluded=True
                )
        return wanted

    def unmatched_tag(self, create: bool) -> str | None:
        """The id of the tag for unmatched expenses, created only when needed."""
        name = self.config.get("unmatchedTag", "splitpro-unmatched")
        for tag in self.sure.tags():
            if tag["name"] == name:
                return tag["id"]
        return self.sure.create_tag(name)["id"] if create else None

    def sync_ledgers(self, live, current, ledgers, unmatched) -> None:
        wanted = self.desired(live, current, unmatched)
        tag = self.unmatched_tag(create=bool(unmatched))
        for currency in wanted.keys() - ledgers.keys():
            self.fail(
                f"expenses in {currency}",
                RuntimeError(f"no account; create a manual {currency} account named "
                             f"'{self.config['accountPrefix']} {currency}'"),
            )
        for currency, account in ledgers.items():
            entries = wanted.get(currency, {})
            ours = {
                tx["external_id"]: tx
                for tx in self.sure.transactions([account["id"]])
                if tx.get("source") == SOURCE
            }
            for key, entry in entries.items():
                try:
                    self.write_entry(account["id"], entry, ours.get(key), tag)
                except SureUnavailable as error:
                    self.fail(f"entry {key}", error)
            for key in ours.keys() - entries.keys():
                try:
                    self.sure.delete_transaction(ours[key]["id"])
                    log.info("deleted entry %s", key)
                except SureUnavailable as error:
                    self.fail(f"entry {key}", error)

    def write_entry(self, account_id: str, entry: Entry, tx: dict | None, tag: str | None) -> None:
        if tx is not None and refs(tx["notes"]).get(entry.external_id) != entry.fingerprint:
            self.sure.delete_transaction(tx["id"])
            tx = None
        if tx is None:
            fields = {
                "account_id": account_id,
                "date": entry.day.isoformat(),
                "amount": amount_text(entry.amount),
                "currency": entry.currency,
                "name": entry.name,
                "notes": entry.notes,
                "external_id": entry.external_id,
                "source": SOURCE,
                "tag_ids": [tag] if entry.unmatched else [],
            }
            if entry.category_id:
                fields["category_id"] = entry.category_id
            tx = self.sure.create_transaction(**fields)
            log.info("wrote entry %s", entry.external_id)
        if entry.excluded and not tx["split_parent"]:
            self.sure.create_split(
                tx["id"], [{"name": entry.name, "amount": amount_text(entry.amount), "excluded": True}]
            )
        tags = {t["id"] for t in tx.get("tags", [])}
        if tag and entry.unmatched != (tag in tags):
            self.sure.update_transaction(tx["id"], tag_ids=sorted(tags ^ {tag}))

    # CHECK

    def reconcile(self, live: list[Expense], ledgers: dict[str, dict]) -> None:
        """Compare each SplitPro account with the balance SplitPro's expenses add up to."""
        for currency, account in ledgers.items():
            expected = sum((-e.net for e in live if e.currency == currency), Decimal(0))
            booked = sum(
                (
                    Decimal(tx["amount_decimal"])
                    for tx in self.sure.transactions([account["id"]])
                    if not tx["split_parent"]
                ),
                Decimal(0),
            )
            if booked != expected:
                self.fail(
                    f"check of {currency}",
                    RuntimeError(f"mismatch: Sure differs from SplitPro by {-(booked - expected)} {currency}"),
                )


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    config = json.loads(Path(os.environ["SPLITPRO_SYNC_CONFIG"]).read_text())
    credentials = Path(os.environ["CREDENTIALS_DIRECTORY"])
    splitpro = SplitPro(config["splitproUrl"], (credentials / "splitpro-api-key").read_text().strip())
    sure = Sure(config["sureUrl"], (credentials / "sure-api-key").read_text().strip())
    try:
        errors = Sync(config, splitpro, sure).run()
    except (SplitProUnavailable, SureUnavailable) as error:
        log.error("failed: %s", error)
        sys.exit(1)
    if errors:
        log.error("failed: %d steps failed; the next run retries them", errors)
        sys.exit(1)
