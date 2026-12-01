#!/usr/bin/env bash
# Removes what scripts/deploy.sh created: the job, the environment, and - only if they
# were created by the deployment (IDENTITY_ID / LOG_ANALYTICS_WORKSPACE_ID empty) - the
# managed identity and Log Analytics workspace. Prerequisites (ACR, Key Vault, GitHub App)
# and the resource group are kept. Usage: scripts/cleanup.sh [--yes]
source "$(dirname "$0")/lib.sh"
require az
load_config

targets=("job $JOB_NAME" "environment $ENVIRONMENT_NAME")
[[ -z "${IDENTITY_ID:-}" ]] && targets+=("identity $IDENTITY_NAME")
[[ -z "${LOG_ANALYTICS_WORKSPACE_ID:-}" ]] && targets+=("workspace $LOG_ANALYTICS_WORKSPACE_NAME")

echo "This deletes from resource group '$RESOURCE_GROUP':"; printf '  - %s\n' "${targets[@]}"
if [[ "${1:-}" != "--yes" ]]; then
  read -r -p "Continue? [y/N] " ans; [[ "$ans" =~ ^[yY]$ ]] || die "aborted"
fi

az containerapp job delete -n "$JOB_NAME" -g "$RESOURCE_GROUP" --yes -o none 2>/dev/null || info "job not found"
az containerapp env delete -n "$ENVIRONMENT_NAME" -g "$RESOURCE_GROUP" --yes -o none 2>/dev/null || info "environment not found"
if [[ -z "${IDENTITY_ID:-}" ]]; then
  az identity delete -n "$IDENTITY_NAME" -g "$RESOURCE_GROUP" -o none 2>/dev/null || info "identity not found"
fi
if [[ -z "${LOG_ANALYTICS_WORKSPACE_ID:-}" ]]; then
  az monitor log-analytics workspace delete -n "$LOG_ANALYTICS_WORKSPACE_NAME" -g "$RESOURCE_GROUP" --yes -o none 2>/dev/null || info "workspace not found"
fi
log "Done. Offline ephemeral runners (if any) are removed by GitHub automatically."
