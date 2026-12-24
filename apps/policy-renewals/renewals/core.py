"""Find policies due for renewal and price them. The factors are made up for the demo."""

import csv
from datetime import date, timedelta
from decimal import ROUND_HALF_UP, Decimal
from pathlib import Path

POLICIES_CSV = Path(__file__).with_name("policies.csv")
INFLATION = Decimal("1.04")
NO_CLAIM_DISCOUNT = Decimal("0.95")
CLAIM_LOADING = Decimal("0.15")


def anniversary(start: date, year: int) -> date:
    try:
        return start.replace(year=year)
    except ValueError:  # 29 February in a non-leap year
        return date(year, 3, 1)


def next_renewal(start: date, today: date) -> date:
    """First policy anniversary on or after today. A policy's start date is not a renewal."""
    year = max(today.year, start.year + 1)
    due = anniversary(start, year)
    return due if due >= today else anniversary(start, year + 1)


def renewal_premium(premium: Decimal, claims: int) -> Decimal:
    factor = NO_CLAIM_DISCOUNT if claims == 0 else 1 + CLAIM_LOADING * claims
    return (premium * INFLATION * factor).quantize(Decimal("0.01"), ROUND_HALF_UP)


def load_policies(path: Path = POLICIES_CSV) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def build_report(policies: list[dict[str, str]], today: date, window_days: int) -> dict:
    """Renewal notices for every policy due from today up to window_days ahead."""
    notices = []
    for policy in policies:
        due = next_renewal(date.fromisoformat(policy["start_date"]), today)
        if due > today + timedelta(days=window_days):
            continue
        current = Decimal(policy["annual_premium"])
        notices.append({
            "policy_number": policy["policy_number"],
            "holder_ref": policy["holder_ref"],
            "product": policy["product"],
            "renewal_date": due.isoformat(),
            "current_premium": str(current),
            "renewal_premium": str(renewal_premium(current, int(policy["claims_last_year"]))),
        })
    notices.sort(key=lambda n: (n["renewal_date"], n["policy_number"]))
    return {
        "run_date": today.isoformat(),
        "window_days": window_days,
        "policies_checked": len(policies),
        "notices": notices,
    }
