# Demo insurance apps

Each app is one container image that runs in both clouds. All data, prices and rules are made up.

| App | Type | Azure (primary) | Alibaba Cloud (DR) |
|---|---|---|---|
| [`quote-portal`](quote-portal) | Customer web app, Node.js, keeps no data | App Service | Function Compute |
| [`claims-api`](claims-api) | REST API with PostgreSQL, Python | Container Apps, PostgreSQL Flexible Server | Function Compute, RDS |
| [`policy-renewals`](policy-renewals) | Daily batch job, Python | Container Apps Job, Blob Storage | Function Compute timer, OSS |

## Run locally

```bash
docker compose -f apps/docker-compose.yml up --build -d
apps/smoke-test.sh          # includes a claims failover between two databases
docker compose -f apps/docker-compose.yml down -v
```

- Quote portal: <http://localhost:18080>
- Claims API docs: <http://localhost:18081/docs> (key: `local-demo-key`)
- Claims API standby: <http://localhost:18082/docs>

## Tests

```bash
cd apps/quote-portal && npm test
cd apps/policy-renewals && pip install -r requirements-dev.txt && python -m pytest

# The claims tests that need a database use the one from docker compose
cd apps/claims-api && pip install -r requirements-dev.txt
DB_HOST=127.0.0.1 DB_PORT=15432 DB_USER=claims DB_PASSWORD=local-only DB_SSLMODE=disable python -m pytest
```

## Release a change

Raise the app's `VERSION` in the same pull request. On merge, the pipeline builds that version, pushes it to each environment's registry and deploys it. Published versions are never replaced, and the `validate` workflow fails if the code changed without a new version.
