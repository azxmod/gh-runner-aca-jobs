#!/usr/bin/env bash
# Runs as root in an isolated build stage. Install ONLY under $DESTDIR (it's copied to / in the
# final image). Inputs (env): VERSION, the resolver's vars (e.g. URL, SHA256), TOOLCACHE_DIR
# (toolcache tools), DESTDIR.
set -euo pipefail
curl -fsSL --retry 3 -o /tmp/pkg "$URL"
echo "$SHA256  /tmp/pkg" | sha256sum -c -
mkdir -p "$DESTDIR/opt/example"
tar -xzf /tmp/pkg -C "$DESTDIR/opt/example"
