"""Demo claims API: submit a claim, triage it, and move it through its lifecycle.

ROLE selects how this copy behaves in the two-cloud setup:
  primary  accepts reads and writes
  standby  accepts reads only, and is kept up to date by claims_api.sync
Only one cloud may be primary at a time (see docs/multi-cloud-dr.md).
"""

import logging
import os
import secrets
from datetime import UTC, date, datetime
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

import psycopg
from fastapi import Depends, FastAPI, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from fastapi.security import APIKeyHeader
from pydantic import BaseModel, Field, field_validator

from . import db, sync
from .rules import TRANSITIONS, triage

log = logging.getLogger("claims_api")
api_key_header = APIKeyHeader(name="X-API-Key", auto_error=False)


def today() -> date:
    return datetime.now(UTC).date()


def require_api_key(key: Annotated[str | None, Depends(api_key_header)]) -> None:
    # A missing API_KEY setting raises KeyError (500): the API never runs open by accident.
    if key is None or not secrets.compare_digest(key.encode(), os.environ["API_KEY"].encode()):
        raise HTTPException(401, "Missing or invalid X-API-Key header")


def is_standby() -> bool:
    return os.environ.get("ROLE", "primary") != "primary"


def require_primary() -> None:
    if is_standby():
        raise HTTPException(503, "This is the read-only standby. Try again later.", {"Retry-After": "300"})


class NewClaim(BaseModel):
    policy_number: str = Field(pattern=r"^[A-Z]{3}-\d{6}$", examples=["MOT-000123"])
    claim_type: Literal["motor", "home", "travel"]
    description: str = Field(min_length=1, max_length=2000)
    amount: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    incident_date: date

    @field_validator("incident_date")
    @classmethod
    def not_in_future(cls, value: date) -> date:
        if value > today():
            raise ValueError("incident_date cannot be in the future")
        return value


class Claim(NewClaim):
    id: UUID
    status: str
    queue: str
    created_at: datetime
    updated_at: datetime


class StatusChange(BaseModel):
    status: Literal["in_review", "approved", "rejected", "paid"]


app = FastAPI(title="Claims API (demo)", version=os.environ.get("APP_VERSION", "dev"))
Authenticated = [Depends(require_api_key)]
Writes = [Depends(require_api_key), Depends(require_primary)]


@app.exception_handler(psycopg.OperationalError)
def database_unavailable(_: Request, exc: psycopg.OperationalError) -> JSONResponse:
    log.error("database unavailable: %s", exc)
    return JSONResponse({"detail": "Database unavailable"}, status_code=503)


@app.get("/healthz")
def healthz() -> dict[str, str]:
    """Liveness: the process is up. Does not touch the database."""
    return {"status": "ok"}


@app.get("/readyz")
def readyz() -> dict[str, str]:
    """Readiness: the database is reachable."""
    with db.connection() as conn:
        conn.execute("SELECT 1")
    return {"status": "ready", "role": "standby" if is_standby() else "primary"}


@app.post("/claims", status_code=201, dependencies=Writes)
def create_claim(claim: NewClaim) -> Claim:
    row = claim.model_dump() | {"queue": triage(claim.amount, claim.incident_date, today())}
    with db.connection() as conn:
        return conn.execute(
            """INSERT INTO claims (policy_number, claim_type, description, amount, incident_date, queue)
               VALUES (%(policy_number)s, %(claim_type)s, %(description)s, %(amount)s, %(incident_date)s, %(queue)s)
               RETURNING *""",
            row,
        ).fetchone()


@app.get("/claims", dependencies=Authenticated)
def list_claims(policy_number: str | None = None, limit: Annotated[int, Query(ge=1, le=100)] = 20) -> list[Claim]:
    with db.connection() as conn:
        return conn.execute(
            """SELECT * FROM claims WHERE %(policy)s::text IS NULL OR policy_number = %(policy)s
               ORDER BY created_at DESC LIMIT %(limit)s""",
            {"policy": policy_number, "limit": limit},
        ).fetchall()


@app.get("/claims/{claim_id}", dependencies=Authenticated)
def get_claim(claim_id: UUID) -> Claim:
    with db.connection() as conn:
        row = conn.execute("SELECT * FROM claims WHERE id = %s", (claim_id,)).fetchone()
    if row is None:
        raise HTTPException(404, "Claim not found")
    return row


@app.post("/claims/{claim_id}/status", dependencies=Writes)
def change_status(claim_id: UUID, change: StatusChange) -> Claim:
    with db.connection() as conn:
        row = conn.execute("SELECT status FROM claims WHERE id = %s FOR UPDATE", (claim_id,)).fetchone()
        if row is None:
            raise HTTPException(404, "Claim not found")
        if change.status not in TRANSITIONS[row["status"]]:
            raise HTTPException(409, f"Cannot move a claim from {row['status']} to {change.status}")
        return conn.execute(
            "UPDATE claims SET status = %s, updated_at = now() WHERE id = %s RETURNING *",
            (change.status, claim_id),
        ).fetchone()


@app.get("/replication/changes", dependencies=Authenticated)
def list_changes(
    since: datetime, after_id: UUID = UUID(int=0), limit: Annotated[int, Query(ge=1, le=500)] = 200
) -> list[Claim]:
    """Claims changed after the (since, after_id) position, oldest first. Read by the standby."""
    with db.connection() as conn:
        return conn.execute(
            """SELECT * FROM claims WHERE (updated_at, id) > (%s, %s)
               ORDER BY updated_at, id LIMIT %s""",
            (since, after_id, limit),
        ).fetchall()


if os.environ.get("SYNC_FUNCTION") == "true":
    # Alibaba Cloud Function Compute timer triggers call POST /invoke. This route exists
    # only in the separate sync function, which has no public HTTP trigger.
    @app.post("/invoke")
    def invoke_sync() -> dict[str, int]:
        return {"applied": sync.run()}
