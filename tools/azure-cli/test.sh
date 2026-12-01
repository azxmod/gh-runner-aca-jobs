#!/usr/bin/env bash
# Inputs (env): VERSION
set -euo pipefail
export AZURE_CORE_COLLECT_TELEMETRY=false
got=$(az version --query '"azure-cli"' -o tsv)
[[ "$got" == "$VERSION" ]] || { echo "az: expected $VERSION, got: $got"; exit 1; }
