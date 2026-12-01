#!/usr/bin/env bash
# Inputs (env): VERSION
set -euo pipefail
terraform version | head -1 | grep -q "Terraform v$VERSION$" || { echo "terraform: expected $VERSION, got: $(terraform version | head -1)"; exit 1; }
