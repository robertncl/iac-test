#!/usr/bin/env bash
# Checks the running local stack, including a claims failover. Start it first:
#   docker compose -f apps/docker-compose.yml up --build -d --wait
set -euo pipefail
cd "$(dirname "$0")"

PORTAL=http://127.0.0.1:18080 PRIMARY=http://127.0.0.1:18081 STANDBY=http://127.0.0.1:18082
KEY='X-API-Key: local-demo-key'
CLAIM='{"policy_number":"MOT-000123","claim_type":"motor","description":"Smoke test","amount":"900","incident_date":"2026-01-02"}'

status() { curl -s -o /dev/null -w '%{http_code}' -H "$KEY" -H 'Content-Type: application/json' "$@"; }
check() { [ "$2" = "$3" ] && echo "ok    $1" || { echo "FAIL  $1: expected $2, got $3"; exit 1; }; }
wait_ready() { curl -sf --retry 20 --retry-delay 1 --retry-all-errors -o /dev/null "$1"; }

trap 'docker compose up -d claims-api claims-api-standby >/dev/null 2>&1' EXIT

for url in "$PORTAL/healthz" "$PRIMARY/readyz" "$STANDBY/readyz"; do wait_ready "$url"; done

check "portal returns a quote" 200 "$(status -H 'Content-Type: application/x-www-form-urlencoded' \
  -d 'product=motor&age=40&sumInsured=20000&claims=0&excess=500' "$PORTAL/quote")"

id=$(curl -sf -H "$KEY" -H 'Content-Type: application/json' -d "$CLAIM" "$PRIMARY/claims" | jq -r .id)
check "standby rejects writes" 503 "$(status -d "$CLAIM" "$STANDBY/claims")"
check "claim is not on the standby yet" 404 "$(status "$STANDBY/claims/$id")"
docker compose exec -T claims-api-standby python -m claims_api.sync
check "claim is on the standby after sync" 200 "$(status "$STANDBY/claims/$id")"

docker compose stop claims-api >/dev/null 2>&1
check "standby serves reads while the primary is down" 200 "$(status "$STANDBY/claims/$id")"
STANDBY_ROLE=primary docker compose up -d --no-deps claims-api-standby >/dev/null 2>&1
wait_ready "$STANDBY/readyz"
check "promoted standby accepts writes" 201 "$(status -d "$CLAIM" "$STANDBY/claims")"
echo "All checks passed"
