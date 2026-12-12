#!/usr/bin/env bash
# Sync every fork with its upstream.
#
#   scripts/sync-upstreams.sh             fetch upstream + fast-forward main (safe, any time)
#   scripts/sync-upstreams.sh --rebase    also rebase each e7 branch onto main:
#                                           - tags e7 first (pre-rebase-YYYY-MM-DD[-HHMM]) so a bad
#                                             rebase can be undone with: git reset --hard <tag>
#                                           - enables rerere, so a conflict resolved once is
#                                             resolved the same way next month
#                                           - stops at the first conflicting repo; resolve, run
#                                             `git -C <repo> rebase --continue`, re-run
# When done, push with `git push --force-with-lease origin e7` per repo and log the run in
# docs/upstream-sync.md. Background: docs/decoupling.md §3.
set -euo pipefail

mode=${1:-}
root=$(cd "$(dirname "$0")/.." && pwd)
repos="stoat web desktop deploy"

if [ "$mode" = "--rebase" ]; then
  for name in $repos; do git -C "$root/$name" config rerere.enabled true; done
fi

for name in $repos; do
  repo="$root/$name"
  echo "== $name =="
  git -C "$repo" fetch -q upstream
  git -C "$repo" checkout -q main
  git -C "$repo" merge -q --ff-only upstream/main
  git -C "$repo" checkout -q e7
  if [ "$mode" = "--rebase" ]; then
    tag="pre-rebase-$(date +%Y-%m-%d)"
    git -C "$repo" tag "$tag" e7 2>/dev/null || git -C "$repo" tag "$tag-$(date +%H%M)" e7
    echo "tagged e7 as $tag (undo with: git -C $name reset --hard $tag)"
    if ! git -C "$repo" rebase main; then
      echo "!! rebase conflict in $name — resolve it, run 'git -C $name rebase --continue', then re-run this script"
      exit 1
    fi
  fi
  echo "main=$(git -C "$repo" rev-parse --short main)  e7=$(git -C "$repo" rev-parse --short e7)  our commits on e7: $(git -C "$repo" rev-list --count main..e7)"
done

if [ "$mode" = "--rebase" ]; then
  cat <<'EOF'

Rebased. Before pushing (docs/decoupling.md §3.2):
  1. locks and .po: take upstream for Cargo.lock / pnpm-lock.yaml / *.po, then regenerate:
       cd web/packages/client && npx lingui extract && npx lingui compile --typescript
         (ar / ca / sq / sv have broken ICU plurals upstream; we fixed them — re-fix if you take upstream .po)
  2. verify (pinned toolchain, docs/deployment.md §1):
       cd stoat && cargo check -p revolt-delta -j 6 && cargo test -p revolt-rooms --lib && cargo test -p revolt-e7 --lib
         (test one -p at a time: with both, serde_json feature unification flips key order in headscale.rs tests)
       cd web/packages/client && npx tsc --noEmit
       cd desktop && npx tsc --noEmit -p tsconfig.json
       node deploy/smoke.mjs && node deploy/smoke-mesh.mjs
  3. push:  git push --force-with-lease origin e7   (and main) in each repo
  4. log the run in docs/upstream-sync.md (date, upstream sha per repo, conflicts, resolutions)
EOF
fi
