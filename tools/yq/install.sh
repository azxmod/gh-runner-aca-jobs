#!/usr/bin/env bash
# Inputs (env): VERSION, URL, SHA256, DESTDIR
set -euo pipefail
curl -fsSL --retry 3 -o /tmp/yq "$URL"
echo "$SHA256  /tmp/yq" | sha256sum -c -
install -D -m 0755 /tmp/yq "$DESTDIR/usr/local/bin/yq"
rm -f /tmp/yq
