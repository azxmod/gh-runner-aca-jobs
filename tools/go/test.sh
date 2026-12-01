#!/usr/bin/env bash
# Inputs (env): VERSION, TOOLCACHE_DIR
set -euo pipefail
go="$TOOLCACHE_DIR/bin/go"
"$go" version | grep -q "go$VERSION " || { echo "go: expected $VERSION, got $("$go" version)"; exit 1; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
printf 'package main\nimport "fmt"\nfunc main() { fmt.Println("go ok") }\n' > "$tmp/main.go"
(cd "$tmp" && GOCACHE="$tmp/cache" GOFLAGS=-mod=mod "$go" run main.go)
