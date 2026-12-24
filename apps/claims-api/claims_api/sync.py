"""Pull claim changes from the primary cloud into the standby: `python -m claims_api.sync`.

Runs on a schedule, on the standby only. Each run re-reads a short overlap, so a
claim committed slightly out of order is not missed, and applies a row only when
it is newer than the local copy. That makes runs safe to repeat.

SYNC_FULL=true reads every claim instead of starting near the newest local one.
Use it after a failback, to pick up claims that were stranded on the old primary.
"""

import json
import os
import urllib.parse
import urllib.request
from collections.abc import Callable
from datetime import UTC, datetime, timedelta

from . import db

OVERLAP = timedelta(minutes=5)
PAGE_SIZE = 200
COLUMNS = ("id", "policy_number", "claim_type", "description", "amount", "incident_date",
           "status", "queue", "created_at", "updated_at")

UPSERT = f"""
INSERT INTO claims ({", ".join(COLUMNS)})
VALUES ({", ".join(f"%({c})s" for c in COLUMNS)})
ON CONFLICT (id) DO UPDATE SET {", ".join(f"{c} = excluded.{c}" for c in COLUMNS[1:])}
WHERE claims.updated_at < excluded.updated_at
"""


def fetch_page(since: str, after_id: str) -> list[dict]:
    query = urllib.parse.urlencode({"since": since, "after_id": after_id, "limit": PAGE_SIZE})
    request = urllib.request.Request(
        f"{os.environ['PEER_URL'].rstrip('/')}/replication/changes?{query}",
        headers={"X-API-Key": os.environ["API_KEY"]},
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        return json.load(response)


def run(fetch: Callable[[str, str], list[dict]] = fetch_page) -> int:
    """Apply all outstanding changes. Returns the number of claims inserted or updated."""
    if os.environ.get("ROLE") != "standby":
        raise RuntimeError("Sync runs only with ROLE=standby, so it can never overwrite the primary")

    with db.connection() as conn:
        latest = conn.execute("SELECT max(updated_at) AS latest FROM claims").fetchone()["latest"]
    full = latest is None or os.environ.get("SYNC_FULL") == "true"
    since = (datetime(1970, 1, 1, tzinfo=UTC) if full else latest - OVERLAP).isoformat()
    after_id, applied = "00000000-0000-0000-0000-000000000000", 0

    while True:
        page = fetch(since, after_id)
        if page:
            with db.connection() as conn:
                applied += sum(conn.execute(UPSERT, row).rowcount for row in page)
            since, after_id = page[-1]["updated_at"], page[-1]["id"]
        if len(page) < PAGE_SIZE:
            print(json.dumps({"event": "sync", "applied": applied, "position": since}), flush=True)
            return applied


if __name__ == "__main__":
    run()
