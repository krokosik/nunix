"""A minimal, read-only client for SplitPro's public API (/api/v1)."""

import json
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Iterator
from decimal import Decimal

# SplitPro stores amounts in minor units of its own currency table (src/lib/currency.ts),
# which has two decimal digits except for these currencies.
DECIMAL_DIGITS = {
    **dict.fromkeys(
        "AFN ALL AMD BIF CLP COP CRC DJF GNF HUF IDR IQD IRR ISK JPY KMF KRW LBP MGA MMK MUR"
        " PKR PYG RSD RWF SOS SYP TZS UGX UZS VND XAF XOF YER ZMK ZWL".split(),
        0,
    ),
    **dict.fromkeys("BHD JOD KWD LYD OMR TND".split(), 3),
}


def to_decimal(minor: int | str, currency: str) -> Decimal:
    """An amount in SplitPro's minor units as a decimal in the currency's major unit."""
    return Decimal(int(minor)).scaleb(-DECIMAL_DIGITS.get(currency, 2))


class SplitProUnavailable(RuntimeError):
    """SplitPro did not answer a request. The next run tries again."""


class SplitPro:
    def __init__(self, base_url: str, api_key: str, timeout: float = 30):
        self.base_url = base_url.rstrip("/")
        self.api_key = api_key
        self.timeout = timeout

    def _query(self, procedure: str, data: dict | None = None):
        url = f"{self.base_url}/api/v1/{procedure}"
        if data is not None:
            url += "?" + urllib.parse.urlencode({"input": json.dumps(data)})
        request = urllib.request.Request(
            url, headers={"Authorization": f"Bearer {self.api_key}", "Accept": "application/json"}
        )
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                payload = json.loads(response.read())
        except urllib.error.HTTPError as error:
            raise SplitProUnavailable(f"{procedure}: HTTP {error.code}") from None
        except (urllib.error.URLError, TimeoutError) as error:
            raise SplitProUnavailable(f"{procedure}: {error.__class__.__name__}") from None
        return payload["result"]["data"]

    def me(self) -> dict:
        return self._query("user.me")

    def expenses(self) -> Iterator[dict]:
        """My share of every expense I take part in, deleted ones included, newest first.

        Each item is my participant row: `amount` is my balance from the expense (positive:
        the others owe it to me) and `expense` the expense itself.
        """
        cursor = None
        while True:
            page = self._query("expense.getAllExpenses", {"limit": 100, "cursor": cursor})
            yield from page["items"]
            cursor = page.get("nextCursor")
            if not cursor:
                return
