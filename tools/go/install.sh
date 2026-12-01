#!/usr/bin/env bash
# Inputs (env): VERSION, URL, SHA256, TOOLCACHE_DIR, DESTDIR
set -euo pipefail
target="$DESTDIR$TOOLCACHE_DIR"
curl -fsSL --retry 3 -o /tmp/go.tar.gz "$URL"
echo "$SHA256  /tmp/go.tar.gz" | sha256sum -c -
mkdir -p "$target"
tar -xzf /tmp/go.tar.gz -C "$target" --strip-components=1
touch "$target.complete"          # toolcache marker expected by actions/setup-go
rm -f /tmp/go.tar.gz
