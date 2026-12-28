"""Parse one PDF from standard input and print the result as JSON.

Runs as a socket-activated instance per document (`Accept=yes`): stdin and
stdout are the connection. It is the only process that holds the PESEL and the
only one that reads untrusted PDF content, and it has no network access.
"""

import json
import os
import sys
from pathlib import Path

from . import mtfi

def main() -> None:
    password = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "pesel").read_text().strip()
    pdf = sys.stdin.buffer.read(mtfi.MAX_PDF_BYTES + 1)
    try:
        if len(pdf) > mtfi.MAX_PDF_BYTES:
            raise mtfi.ParseError("document too large")
        result = {"confirmation": mtfi.parse(mtfi.decrypt_text(pdf, password)).to_json()}
    except mtfi.NotEncrypted:
        result = {"skip": "not encrypted"}
    except mtfi.ParseError as error:
        result = {"error": str(error)}
    except Exception as error:  # noqa: BLE001 - a malformed PDF can raise anything
        result = {"error": f"unreadable document ({error.__class__.__name__})"}
    sys.stdout.write(json.dumps(result))
    sys.stdout.flush()
