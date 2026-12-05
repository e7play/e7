#!/usr/bin/env bash
# Probe the Microsoft eval-center ISO redirectors (Windows 10 / 11 Enterprise Evaluation).
which swtpm 2>/dev/null || echo "no swtpm"
mkdir -p ~/iso ~/vm
for name in win10 win11; do
  if [ "$name" = win10 ]; then link=2195404; else link=2195339; fi
  url="https://go.microsoft.com/fwlink/p/?LinkID=$link&clcid=0x804"
  echo "== $name =="
  curl -sIL -m 40 "$url" | grep -iE '^HTTP|^location:|^content-length' | tail -4
done
