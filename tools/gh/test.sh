#!/usr/bin/env bash
# Inputs (env): VERSION
set -euo pipefail
gh --version | grep -q "gh version $VERSION " || { echo "gh: expected $VERSION, got: $(gh --version | head -1)"; exit 1; }
