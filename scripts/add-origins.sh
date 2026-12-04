#!/usr/bin/env bash
# Add/point the "origin" remote of every fork at our GitHub copies and push main + e7.
# Usage: scripts/add-origins.sh <github-owner> [ssh|https]
set -euo pipefail

owner=${1:?usage: $0 <github-owner> [ssh|https]}
proto=${2:-ssh}
root=$(cd "$(dirname "$0")/.." && pwd)

for name in stoat web desktop deploy; do
  repo="$root/$name"
  if [ "$proto" = "https" ]; then
    url="https://github.com/$owner/$name.git"
  else
    url="git@github.com:$owner/$name.git"
  fi
  if git -C "$repo" remote get-url origin >/dev/null 2>&1; then
    git -C "$repo" remote set-url origin "$url"
  else
    git -C "$repo" remote add origin "$url"
  fi
  git -C "$repo" push -q -u origin main
  git -C "$repo" push -q -u origin e7
  echo "$name -> $url (main, e7 pushed)"
done
