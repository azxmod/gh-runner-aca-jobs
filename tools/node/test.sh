#!/usr/bin/env bash
# Inputs (env): VERSION, TOOLCACHE_DIR
set -euo pipefail
bin="$TOOLCACHE_DIR/bin"
[[ "$("$bin/node" --version)" == "v$VERSION" ]] || { echo "node: expected v$VERSION"; exit 1; }
"$bin/node" -e 'console.log("node ok", process.version)'
"$bin/npm" --version >/dev/null
