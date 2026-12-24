#!/usr/bin/env bash
# Prints the deployments to run as a JSON array, for a workflow matrix.
#
#   discover.sh <root>    root is deployments or alicloud/deployments
#
# Environment: EVENT, INPUT_DEPLOYMENT (manual runs), BASE_SHA, HEAD_SHA
# A change under apps/<name>/ selects the deployment <name>.
set -euo pipefail
root=$1
all=$(find "$root" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)

if [ "$EVENT" = "workflow_dispatch" ]; then
  if [ "$INPUT_DEPLOYMENT" = "all" ]; then
    selected=$all
  elif grep -qxF -- "$INPUT_DEPLOYMENT" <<<"$all"; then
    selected=$INPUT_DEPLOYMENT
  else
    echo "::error::Unknown deployment '$INPUT_DEPLOYMENT'. Valid: $(echo $all)" >&2
    exit 1
  fi
# Changes to the pipeline itself, or a diff that cannot be computed, re-run everything.
elif changed=$(git diff --name-only "$BASE_SHA" "$HEAD_SHA" 2>/dev/null) \
  && ! grep -qE '^\.github/(workflows|scripts)/' <<<"$changed"; then
  selected=$(sed -nE "s#^($root|apps)/([^/]+)/.*#\2#p" <<<"$changed" | sort -u | grep -Fx -f <(echo "$all") || true)
else
  selected=$all
fi

printf '%s\n' $selected | jq -R 'select(length > 0)' | jq -sc .
