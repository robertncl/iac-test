import json
import threading
import urllib.error
import urllib.request
from datetime import date
from decimal import Decimal
from http.server import ThreadingHTTPServer

import pytest
from renewals import core, job
from renewals.fc_server import Handler


@pytest.mark.parametrize(
    ("start", "today", "due"),
    [
        ("2020-06-15", "2026-06-15", "2026-06-15"),  # due today
        ("2020-06-14", "2026-06-15", "2027-06-14"),  # just passed
        ("2020-01-05", "2026-12-24", "2027-01-05"),  # across new year
        ("2024-02-29", "2026-02-20", "2026-03-01"),  # leap day
        ("2026-06-15", "2026-06-15", "2027-06-15"),  # starts today, so not a renewal
    ],
)
def test_next_renewal(start, today, due):
    assert core.next_renewal(date.fromisoformat(start), date.fromisoformat(today)) == date.fromisoformat(due)


def test_renewal_premium():
    assert core.renewal_premium(Decimal("100.00"), 0) == Decimal("98.80")
    assert core.renewal_premium(Decimal("100.00"), 2) == Decimal("135.20")


def test_report_covers_window_only():
    report = core.build_report(core.load_policies(), date(2026, 12, 20), 30)
    dates = [n["renewal_date"] for n in report["notices"]]
    assert dates == ["2026-12-24", "2027-01-04", "2027-01-14"]


def test_job_writes_report_and_is_repeatable(tmp_path, monkeypatch):
    monkeypatch.setenv("OUTPUT_DIR", str(tmp_path))
    first, second = job.run(date(2026, 3, 1)), job.run(date(2026, 3, 1))
    assert first == second
    assert len(json.loads((tmp_path / "renewals/2026-03-01.json").read_text())["notices"]) == first["notices"] == 3


@pytest.fixture
def server():
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{httpd.server_port}"
    httpd.shutdown()


def test_function_invoke(server, tmp_path, monkeypatch):
    monkeypatch.setenv("OUTPUT_DIR", str(tmp_path))
    with urllib.request.urlopen(f"{server}/invoke", data=b"{}") as res:
        assert json.load(res)["notices"] >= 0
    assert list(tmp_path.glob("renewals/*.json"))


def test_function_reports_failure(server, monkeypatch):
    monkeypatch.setenv("STORAGE_BACKEND", "nope")
    with pytest.raises(urllib.error.HTTPError) as err:
        urllib.request.urlopen(f"{server}/invoke", data=b"{}")
    assert err.value.code == 500
