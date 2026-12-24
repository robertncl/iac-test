"""The API tests need PostgreSQL: set DB_HOST, DB_USER, DB_PASSWORD (see apps/README.md)."""

import os
from datetime import date, datetime, timedelta
from decimal import Decimal

import pytest
from claims_api import db, sync
from claims_api.main import app, today
from claims_api.rules import triage
from fastapi.testclient import TestClient

TODAY = date(2026, 6, 30)
needs_db = pytest.mark.skipif("DB_HOST" not in os.environ, reason="DB_HOST is not set")


@pytest.mark.parametrize(
    ("amount", "days_ago", "queue"),
    [("1000", 1, "fast_track"), ("1000.01", 1, "standard"), ("25000", 30, "standard"),
     ("25000.01", 1, "specialist"), ("100", 31, "specialist")],
)
def test_triage(amount, days_ago, queue):
    assert triage(Decimal(amount), TODAY - timedelta(days=days_ago), TODAY) == queue


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setenv("API_KEY", "test-key")
    return TestClient(app, headers={"X-API-Key": "test-key"})


def claim(**overrides):
    return {"policy_number": "MOT-000123", "claim_type": "motor", "description": "Rear bumper",
            "amount": "850.50", "incident_date": today().isoformat()} | overrides


def test_health_needs_no_key(client):
    assert client.get("/healthz", headers={"X-API-Key": ""}).status_code == 200


@pytest.mark.parametrize("key", ["", "wrong", "clé"])
def test_rejects_bad_key(client, key):
    assert client.get("/claims", headers={"X-API-Key": key.encode()}).status_code == 401


@pytest.mark.parametrize(
    "bad", [{"amount": "0"}, {"policy_number": "x"}, {"incident_date": "2999-01-01"}, {"claim_type": "pet"}]
)
def test_rejects_invalid_claim(client, bad):
    assert client.post("/claims", json=claim(**bad)).status_code == 422


def test_reports_unreachable_database(client, monkeypatch):
    for name, value in {"DB_HOST": "127.0.0.1", "DB_PORT": "1", "DB_USER": "x", "DB_PASSWORD": "x"}.items():
        monkeypatch.setenv(name, value)
    assert client.get("/readyz").status_code == 503


@needs_db
def test_claim_lifecycle(client):
    assert client.get("/readyz").status_code == 200
    created = client.post("/claims", json=claim())
    assert created.status_code == 201, created.text
    body = created.json()
    assert (body["status"], body["queue"], body["amount"]) == ("submitted", "fast_track", "850.50")

    url = f"/claims/{body['id']}"
    assert client.post(f"{url}/status", json={"status": "paid"}).status_code == 409
    for status in ("in_review", "approved", "paid"):
        assert client.post(f"{url}/status", json={"status": status}).json()["status"] == status
    assert client.get(url).json()["status"] == "paid"


@needs_db
def test_list_and_missing(client):
    client.post("/claims", json=claim(policy_number="HOM-000777", claim_type="home"))
    listed = client.get("/claims", params={"policy_number": "HOM-000777", "limit": 5}).json()
    assert listed and {c["policy_number"] for c in listed} == {"HOM-000777"}
    assert client.get("/claims/00000000-0000-0000-0000-000000000000").status_code == 404


def test_standby_rejects_writes(client, monkeypatch):
    monkeypatch.setenv("ROLE", "standby")
    assert client.post("/claims", json=claim()).status_code == 503
    url = "/claims/00000000-0000-0000-0000-000000000000/status"
    assert client.post(url, json={"status": "paid"}).status_code == 503


def test_sync_refuses_to_run_on_primary(monkeypatch):
    monkeypatch.setenv("ROLE", "primary")
    with pytest.raises(RuntimeError):
        sync.run(lambda since, after_id: [])


def test_sync_route_is_off_by_default(client):
    assert client.post("/invoke").status_code == 404


@needs_db
def test_change_feed_pages_without_gaps(client):
    ids = [client.post("/claims", json=claim()).json() for _ in range(3)]
    before = datetime.fromisoformat(ids[0]["updated_at"]) - timedelta(microseconds=1)
    position, seen = {"since": before.isoformat()}, []
    while page := client.get("/replication/changes", params=position | {"limit": 1}).json():
        seen.append(page[0]["id"])
        position = {"since": page[0]["updated_at"], "after_id": page[0]["id"]}
    assert seen == [c["id"] for c in ids]


@needs_db
def test_full_sync_starts_from_the_beginning(client, monkeypatch):
    client.post("/claims", json=claim())
    monkeypatch.setenv("ROLE", "standby")
    starts = []
    fetch = lambda since, after_id: starts.append(since) or []  # noqa: E731
    sync.run(fetch)
    monkeypatch.setenv("SYNC_FULL", "true")
    sync.run(fetch)
    assert not starts[0].startswith("1970") and starts[1].startswith("1970")


@needs_db
def test_sync_applies_only_newer_rows(client, monkeypatch):
    row = client.post("/claims", json=claim()).json()
    stamp = datetime.fromisoformat(row["updated_at"])
    monkeypatch.setenv("ROLE", "standby")

    def pull(**changes):
        return sync.run(lambda since, after_id: [row | changes])

    assert pull(status="paid", updated_at=(stamp - timedelta(seconds=1)).isoformat()) == 0
    newer = {"status": "in_review", "updated_at": (stamp + timedelta(seconds=1)).isoformat()}
    assert pull(**newer) == 1
    assert pull(**newer) == 0
    assert client.get(f"/claims/{row['id']}").json()["status"] == "in_review"
    with db.connection() as conn:  # keep "latest" realistic for other tests
        conn.execute("DELETE FROM claims WHERE id = %s", (row["id"],))
