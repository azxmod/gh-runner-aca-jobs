#!/usr/bin/env bash
# Inputs (env): VERSION
set -euo pipefail
export POWERSHELL_TELEMETRY_OPTOUT=1 POWERSHELL_UPDATECHECK=Off
# shellcheck disable=SC2016  # $PSVersionTable is PowerShell, not bash
out=$(pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()')
[[ "$out" == "$VERSION" ]] || { echo "pwsh: expected $VERSION, got: $out"; exit 1; }
