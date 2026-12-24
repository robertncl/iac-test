"""PostgreSQL access.

DB_AUTH selects how the app signs in:
  password  DB_PASSWORD (Alibaba Cloud RDS, local development)
  entra     short-lived Entra ID token for the app's managed identity (Azure)
"""

import os
from collections.abc import Iterator
from contextlib import contextmanager
from functools import lru_cache

import psycopg
from psycopg.rows import dict_row

ENTRA_SCOPE = "https://ossrdbms-aad.database.windows.net/.default"

SCHEMA = """
CREATE TABLE IF NOT EXISTS claims (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    policy_number text NOT NULL,
    claim_type    text NOT NULL,
    description   text NOT NULL,
    amount        numeric(12, 2) NOT NULL,
    incident_date date NOT NULL,
    status        text NOT NULL DEFAULT 'submitted',
    queue         text NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS claims_policy_number ON claims (policy_number);
CREATE INDEX IF NOT EXISTS claims_change_feed ON claims (updated_at, id);
"""

_schema_ready = False


@lru_cache
def _credential():
    from azure.identity import ManagedIdentityCredential

    return ManagedIdentityCredential(client_id=os.environ["AZURE_CLIENT_ID"])


def _password() -> str:
    if os.environ.get("DB_AUTH", "password") == "entra":
        return _credential().get_token(ENTRA_SCOPE).token  # cached by azure-identity until near expiry
    return os.environ["DB_PASSWORD"]


@contextmanager
def connection() -> Iterator[psycopg.Connection]:
    """One transaction on a fresh connection: commits on success, rolls back on error."""
    global _schema_ready
    with psycopg.connect(
        host=os.environ["DB_HOST"],
        port=os.environ.get("DB_PORT", "5432"),
        dbname=os.environ.get("DB_NAME", "claims"),
        user=os.environ["DB_USER"],
        password=_password(),
        sslmode=os.environ.get("DB_SSLMODE", "require"),
        connect_timeout=5,
        row_factory=dict_row,
    ) as conn:
        if not _schema_ready:
            # The lock stops two starting instances from creating the table at once.
            conn.execute("SELECT pg_advisory_xact_lock(727001)")
            conn.execute(SCHEMA)
            conn.commit()
            _schema_ready = True
        yield conn
