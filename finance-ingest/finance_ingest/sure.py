"""A minimal client for the Sure REST API (/api/v1), as far as the ingest needs it."""

import json
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Iterator


class SureUnavailable(RuntimeError):
    """Sure did not accept a request. The caller retries the whole message later."""

    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


class Sure:
    def __init__(self, base_url: str, api_key: str, timeout: float = 30):
        self.base_url = base_url.rstrip("/")
        self.api_key = api_key
        self.timeout = timeout

    def _request(self, method: str, path: str, body: dict | None = None, query: dict | None = None) -> dict:
        url = f"{self.base_url}/api/v1/{path}"
        if query:
            url += "?" + urllib.parse.urlencode(query, doseq=True)
        request = urllib.request.Request(
            url,
            method=method,
            data=None if body is None else json.dumps(body).encode(),
            headers={
                "X-Api-Key": self.api_key,
                "Accept": "application/json",
                "Content-Type": "application/json",
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                payload = response.read()
        except urllib.error.HTTPError as error:
            # The response body may echo submitted values, so only the status is kept.
            raise SureUnavailable(f"{method} {path.split('/')[0]}: HTTP {error.code}", error.code) from None
        except (urllib.error.URLError, TimeoutError) as error:
            raise SureUnavailable(f"{method} {path.split('/')[0]}: {error.__class__.__name__}") from None
        return json.loads(payload) if payload else {}

    def _paginate(self, path: str, key: str, query: dict) -> Iterator[dict]:
        page = 1
        while True:
            result = self._request("GET", path, query={**query, "page": page, "per_page": 100})
            yield from result[key]
            if page >= result["pagination"]["total_pages"]:
                return
            page += 1

    def account_id(self, name: str) -> str:
        matches = [a["id"] for a in self._paginate("accounts", "accounts", {}) if a["name"] == name]
        if len(matches) != 1:
            raise SureUnavailable(f"expected one account with the configured name, found {len(matches)}")
        return matches[0]

    def trades(self, account_id: str) -> list[dict]:
        return list(self._paginate("trades", "trades", {"account_id": account_id}))

    def create_trade(self, **trade) -> dict:
        return self._request("POST", "trades", {"trade": trade})

    def update_trade(self, trade_id: str, **trade) -> dict:
        return self._request("PATCH", f"trades/{trade_id}", {"trade": trade})

    def delete_trade(self, trade_id: str) -> None:
        self._request("DELETE", f"trades/{trade_id}")

    def add_prices(self, security_id: str, prices: list[dict]) -> None:
        self._request("POST", "security_prices", {"security_id": security_id, "prices": prices})

    def accounts(self) -> list[dict]:
        return list(self._paginate("accounts", "accounts", {}))

    def categories(self) -> list[dict]:
        return list(self._paginate("categories", "categories", {}))

    def tags(self) -> list[dict]:
        return self._request("GET", "tags")

    def create_tag(self, name: str) -> dict:
        return self._request("POST", "tags", {"tag": {"name": name}})

    def transactions(self, account_ids: list[str], **query) -> list[dict]:
        """Every transaction of these accounts, split parents and their children alike."""
        return list(self._paginate("transactions", "transactions", {"account_ids[]": account_ids, **query}))

    def create_transaction(self, **transaction) -> dict:
        return self._request("POST", "transactions", {"transaction": transaction})

    def update_transaction(self, transaction_id: str, **transaction) -> dict:
        return self._request("PATCH", f"transactions/{transaction_id}", {"transaction": transaction})

    def delete_transaction(self, transaction_id: str) -> None:
        self._request("DELETE", f"transactions/{transaction_id}")

    def split(self, transaction_id: str) -> dict:
        return self._request("GET", f"transactions/{transaction_id}/split")

    def create_split(self, transaction_id: str, parts: list[dict]) -> dict:
        return self._request("POST", f"transactions/{transaction_id}/split", {"split": {"splits": parts}})

    def update_split(self, transaction_id: str, parts: list[dict]) -> dict:
        return self._request("PATCH", f"transactions/{transaction_id}/split", {"split": {"splits": parts}})

    def delete_split(self, transaction_id: str) -> None:
        self._request("DELETE", f"transactions/{transaction_id}/split")
