#!/usr/bin/env bash
# Prints the GitHub App installation ID for GITHUB_OWNER (org scope) or GITHUB_OWNER/GITHUB_REPO (repo scope).
# Needed as input for Bicep/Terraform; scripts/deploy.sh looks it up by itself.
source "$(dirname "$0")/lib.sh"
require az curl jq openssl
load_config
validate_github_config
[[ "$AUTH_MODE" == "app" ]] || die "only applies to AUTH_MODE=app"
lookup_installation_id; echo
