"""One-shot batch run: `python -m renewals.job`. Exits non-zero on failure."""

import json
import os
from datetime import UTC, date, datetime

from . import core, storage


def run(today: date | None = None, oss_credentials: tuple[str, str, str] | None = None) -> dict:
    today = today or datetime.now(UTC).date()
    window = int(os.environ.get("RENEWAL_WINDOW_DAYS", "30"))
    report = core.build_report(core.load_policies(), today, window)
    location = storage.write(
        f"renewals/{today.isoformat()}.json", json.dumps(report, indent=2).encode(), oss_credentials
    )
    summary = {"run_date": report["run_date"], "notices": len(report["notices"]), "location": location}
    print(json.dumps(summary), flush=True)
    return summary


if __name__ == "__main__":
    run()
