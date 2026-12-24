#!/usr/bin/env bash
# Fails when an app changed but its VERSION did not. Published versions are never
# replaced, so without a new version the change would not be deployed.
#
#   check-versions.sh <base commit>
set -euo pipefail
base=$1 failed=0
for dir in apps/*/; do
  app=$(basename "$dir")
  git cat-file -e "$base:apps/$app/VERSION" 2>/dev/null || continue # new app
  changed=$(git diff --name-only "$base" -- "apps/$app" ":!apps/$app/tests" ":!apps/$app/test" ":!apps/$app/requirements-dev.txt" ":!apps/$app/*.md")
  if [ -n "$changed" ] && [ "$(git show "$base:apps/$app/VERSION")" = "$(cat "apps/$app/VERSION")" ]; then
    echo "::error file=apps/$app/VERSION::apps/$app changed. Raise its VERSION so that the change is deployed."
    failed=1
  fi
done
exit $failed
