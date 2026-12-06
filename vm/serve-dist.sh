#!/usr/bin/env bash
# Serve dist/ to the VM (inside the guest: http://10.0.2.2:8090).
# dist/ is git-ignored, so the guest bootstrap script lives in vm/ and is linked into it.
cd "$(dirname "$0")/.." || exit 1
ln -sfn ../vm/e7-guest-setup.ps1 dist/e7-guest-setup.ps1
exec python3 -m http.server 8090 --bind 0.0.0.0 --directory dist
