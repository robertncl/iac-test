"""Claim triage and lifecycle rules. The thresholds are made up for the demo."""

from datetime import date
from decimal import Decimal

FAST_TRACK_LIMIT = Decimal(1000)
SPECIALIST_LIMIT = Decimal(25000)
LATE_REPORT_DAYS = 30

# status -> statuses it may move to
TRANSITIONS: dict[str, set[str]] = {
    "submitted": {"in_review"},
    "in_review": {"approved", "rejected"},
    "approved": {"paid"},
    "rejected": set(),
    "paid": set(),
}


def triage(amount: Decimal, incident_date: date, today: date) -> str:
    """Pick the handling queue for a new claim."""
    if amount > SPECIALIST_LIMIT or (today - incident_date).days > LATE_REPORT_DAYS:
        return "specialist"
    return "fast_track" if amount <= FAST_TRACK_LIMIT else "standard"
