#!/usr/bin/env bash
# Serve dist/ to the VM (inside the guest: http://10.0.2.2:8090)
cd "$(dirname "$0")/.."
exec python3 -m http.server 8090 --bind 0.0.0.0 --directory dist
