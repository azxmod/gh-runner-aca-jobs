#!/usr/bin/env bash
# Inputs (env): VERSION, URL, SHA256, TOOLCACHE_DIR, DESTDIR
set -euo pipefail
target="$DESTDIR$TOOLCACHE_DIR"
curl -fsSL --retry 3 -o /tmp/node.tar.xz "$URL"
echo "$SHA256  /tmp/node.tar.xz" | sha256sum -c -
mkdir -p "$target"
tar -xJf /tmp/node.tar.xz -C "$target" --strip-components=1
touch "$target.complete"          # toolcache marker expected by actions/setup-node
rm -f /tmp/node.tar.xz
