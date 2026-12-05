#!/usr/bin/env bash
# Unpack (when the zip is newer than the extracted binary) and launch the e7 desktop client.
# E7_WEB_URL overrides the instance URL.
cd "$(dirname "$0")" || exit 1
mkdir -p run
zip=dist/e7-linux-x64-1.7.0.zip
if [ ! -x run/e7-linux-x64/e7 ] || [ "$zip" -nt run/e7-linux-x64/e7 ]; then
  rm -rf run/e7-linux-x64
  unzip -qo "$zip" -d run
fi
exec run/e7-linux-x64/e7 "$@"
