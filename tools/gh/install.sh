#!/usr/bin/env bash
# Inputs (env): VERSION, URL, SHA256, DESTDIR
set -euo pipefail
curl -fsSL --retry 3 -o /tmp/gh.tar.gz "$URL"
echo "$SHA256  /tmp/gh.tar.gz" | sha256sum -c -
mkdir -p /tmp/gh "$DESTDIR/usr/local/bin" "$DESTDIR/usr/local/share/man/man1"
tar -xzf /tmp/gh.tar.gz -C /tmp/gh --strip-components=1
install -m 0755 /tmp/gh/bin/gh "$DESTDIR/usr/local/bin/gh"
cp /tmp/gh/share/man/man1/* "$DESTDIR/usr/local/share/man/man1/" 2>/dev/null || true
rm -rf /tmp/gh /tmp/gh.tar.gz
