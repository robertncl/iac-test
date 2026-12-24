#!/usr/bin/env bash
# Builds apps/<app> and pushes it as <registry>/<app>:<VERSION>, unless that
# version is already there. Published versions are never replaced.
#
#   publish-image.sh <app> <registry>
set -euo pipefail
app=$1
image="$2/$app:$(tr -d '[:space:]' <"apps/$app/VERSION")"

if docker manifest inspect "$image" >/dev/null 2>&1; then
  echo "$image is already published"
else
  docker build --platform linux/amd64 --tag "$image" "apps/$app"
  docker push "$image"
fi
