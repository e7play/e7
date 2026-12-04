#!/usr/bin/env bash
# Fetch every fork's upstream, fast-forward its main, and optionally rebase e7 onto it.
# Usage: scripts/sync-upstreams.sh [--rebase]
set -euo pipefail

rebase=${1:-}
root=$(cd "$(dirname "$0")/.." && pwd)

for name in stoat web desktop deploy; do
  repo="$root/$name"
  echo "== $name =="
  git -C "$repo" fetch -q upstream
  git -C "$repo" checkout -q main
  git -C "$repo" merge -q --ff-only upstream/main
  git -C "$repo" checkout -q e7
  if [ "$rebase" = "--rebase" ]; then
    if ! git -C "$repo" rebase main; then
      echo "!! rebase conflict in $name — resolve it, run 'git -C $name rebase --continue', then re-run this script"
      exit 1
    fi
  fi
  echo "main=$(git -C "$repo" rev-parse --short main)  e7=$(git -C "$repo" rev-parse --short e7)  our commits on e7: $(git -C "$repo" rev-list --count main..e7)"
done
