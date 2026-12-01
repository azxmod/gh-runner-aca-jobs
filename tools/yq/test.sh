#!/usr/bin/env bash
# Inputs (env): VERSION
set -euo pipefail
yq --version | grep -q "v$VERSION\b" || { echo "yq: expected $VERSION, got: $(yq --version)"; exit 1; }
[[ "$(echo 'a: {b: ok}' | yq '.a.b')" == ok ]]
