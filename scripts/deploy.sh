#!/usr/bin/env bash
# Deploys the runner environment + event-driven job with the Azure CLI.
# Prerequisites: ACR with the image (create-acr.sh, build-image.sh), Key Vault with the
# credential (create-keyvault.sh, store-secret.sh), GitHub App installed (or a PAT).
# Safe to re-run: existing resources are reused, the job is updated in place.
source "$(dirname "$0")/lib.sh"
require az curl jq openssl
load_config
require_vars RESOURCE_GROUP LOCATION ENVIRONMENT_NAME JOB_NAME ACR_NAME KEY_VAULT_NAME IMAGE_REPOSITORY IMAGE_TAG
validate_github_config

log "Checking prerequisites"
az extension add --name containerapp --upgrade --only-show-errors
for ns in Microsoft.App Microsoft.OperationalInsights; do
  [[ "$(az provider show -n $ns --query registrationState -o tsv)" == "Registered" ]] || az provider register -n $ns --wait
done
ACR_ID=$(az acr show -n "$ACR_NAME" -g "$ACR_RESOURCE_GROUP" --query id -o tsv) || die "ACR $ACR_NAME not found (scripts/create-acr.sh)"
ACR_SERVER=$(az acr show -n "$ACR_NAME" -g "$ACR_RESOURCE_GROUP" --query loginServer -o tsv)
az acr repository show -n "$ACR_NAME" --image "$IMAGE_REPOSITORY:$IMAGE_TAG" -o none 2>/dev/null \
  || die "image $IMAGE_REPOSITORY:$IMAGE_TAG not in $ACR_NAME (scripts/build-image.sh)"
KV_ID=$(az keyvault show -n "$KEY_VAULT_NAME" -g "$KEY_VAULT_RESOURCE_GROUP" --query id -o tsv) || die "Key Vault $KEY_VAULT_NAME not found"
KV_URI=$(az keyvault show -n "$KEY_VAULT_NAME" -g "$KEY_VAULT_RESOURCE_GROUP" --query properties.vaultUri -o tsv)
SECRET_URL="${KV_URI%/}/secrets/$KEY_VAULT_SECRET_NAME"
az keyvault secret show --id "$SECRET_URL" --query id -o none 2>/dev/null \
  || warn "cannot read $SECRET_URL as you (fine if you lack read access; the managed identity must have it)"

if [[ "$AUTH_MODE" == "app" && -z "${GITHUB_APP_INSTALLATION_ID:-}" ]]; then
  log "Looking up GitHub App installation ID"
  GITHUB_APP_INSTALLATION_ID=$(lookup_installation_id)
  info "installation ID: $GITHUB_APP_INSTALLATION_ID"
fi

log "Resource group $RESOURCE_GROUP"
az group create -n "$RESOURCE_GROUP" -l "$LOCATION" -o none

# --- Log Analytics (existing or new) ----------------------------------------
if [[ -z "${LOG_ANALYTICS_WORKSPACE_ID:-}" ]]; then
  log "Log Analytics workspace $LOG_ANALYTICS_WORKSPACE_NAME"
  LOG_ANALYTICS_WORKSPACE_ID=$(az monitor log-analytics workspace create -g "$RESOURCE_GROUP" \
    -n "$LOG_ANALYTICS_WORKSPACE_NAME" -l "$LOCATION" --query id -o tsv)
else
  log "Using existing Log Analytics workspace"
fi
LAW_CUSTOMER_ID=$(az monitor log-analytics workspace show --ids "$LOG_ANALYTICS_WORKSPACE_ID" --query customerId -o tsv)
LAW_KEY=$(az monitor log-analytics workspace get-shared-keys --ids "$LOG_ANALYTICS_WORKSPACE_ID" --query primarySharedKey -o tsv)

# --- Managed identity (existing or new) -------------------------------------
if [[ -z "${IDENTITY_ID:-}" ]]; then
  log "Managed identity $IDENTITY_NAME"
  az identity create -n "$IDENTITY_NAME" -g "$RESOURCE_GROUP" -l "$LOCATION" -o none
  IDENTITY_ID=$(az identity show -n "$IDENTITY_NAME" -g "$RESOURCE_GROUP" --query id -o tsv)
else
  log "Using existing managed identity"
fi
IDENTITY_PRINCIPAL_ID=$(az identity show --ids "$IDENTITY_ID" --query principalId -o tsv)

if [[ "$ASSIGN_ROLES" == "true" ]]; then
  log "Role assignments (AcrPull, Key Vault Secrets User)"
  for pair in "AcrPull|$ACR_ID" "Key Vault Secrets User|$KV_ID"; do
    role="${pair%%|*}"; scope="${pair#*|}"
    if [[ -z "$(az role assignment list --assignee "$IDENTITY_PRINCIPAL_ID" --role "$role" --scope "$scope" --query '[0].id' -o tsv)" ]]; then
      az role assignment create --assignee-object-id "$IDENTITY_PRINCIPAL_ID" --assignee-principal-type ServicePrincipal \
        --role "$role" --scope "$scope" -o none
      NEW_ROLES=1
    fi
  done
  if [[ -n "${NEW_ROLES:-}" ]]; then info "waiting 60s for RBAC propagation"; sleep 60; fi
fi

# --- Container Apps environment ---------------------------------------------
log "Container Apps environment $ENVIRONMENT_NAME"
if az containerapp env show -n "$ENVIRONMENT_NAME" -g "$RESOURCE_GROUP" -o none 2>/dev/null; then
  info "already exists"
else
  env_args=(--name "$ENVIRONMENT_NAME" --resource-group "$RESOURCE_GROUP" --location "$LOCATION"
            --logs-destination log-analytics --logs-workspace-id "$LAW_CUSTOMER_ID" --logs-workspace-key "$LAW_KEY"
            --enable-workload-profiles true)
  if [[ -n "${INFRASTRUCTURE_SUBNET_ID:-}" ]]; then
    env_args+=(--infrastructure-subnet-resource-id "$INFRASTRUCTURE_SUBNET_ID")
    [[ "$INTERNAL_ONLY" == "true" ]] && env_args+=(--internal-only true)
  fi
  az containerapp env create "${env_args[@]}" -o none
fi

# --- Job ----------------------------------------------------------------------
secret="$JOB_SECRET_NAME=keyvaultref:$SECRET_URL,identityref:$IDENTITY_ID"

env_vars=(
  "AUTH_MODE=$AUTH_MODE"
  "RUNNER_SCOPE=$RUNNER_SCOPE"
  "GH_OWNER=$GITHUB_OWNER"
  "GH_URL=$GITHUB_URL"
  "GH_API_URL=$GITHUB_API_URL"
  "RUNNER_NAME_PREFIX=${RUNNER_NAME_PREFIX:-aca}"
)
metadata=(
  "githubApiURL=$GITHUB_API_URL"
  "owner=$GITHUB_OWNER"
  "runnerScope=$RUNNER_SCOPE"
  "targetWorkflowQueueLength=1"
  "enableEtags=true"
)
if [[ "$RUNNER_SCOPE" == "repo" ]]; then
  env_vars+=("GH_REPO=$GITHUB_REPO")
  metadata+=("repos=$GITHUB_REPO")
elif [[ -n "${GITHUB_REPOS:-}" ]]; then
  metadata+=("repos=$GITHUB_REPOS")
fi
[[ -n "${RUNNER_LABELS:-}" ]] && { env_vars+=("RUNNER_LABELS=$RUNNER_LABELS"); metadata+=("labels=$RUNNER_LABELS"); }
if [[ "${RUNNER_NO_DEFAULT_LABELS:-false}" == "true" ]]; then
  [[ -n "${RUNNER_LABELS:-}" ]] || die "RUNNER_NO_DEFAULT_LABELS=true requires RUNNER_LABELS"
  env_vars+=("RUNNER_NO_DEFAULT_LABELS=true")
  metadata+=("noDefaultLabels=true")
fi
[[ -n "${RUNNER_GROUP:-}" ]] && env_vars+=("RUNNER_GROUP=$RUNNER_GROUP")

if [[ "$AUTH_MODE" == "app" ]]; then
  env_vars+=("GH_APP_ID=$GITHUB_APP_ID" "GH_APP_INSTALLATION_ID=$GITHUB_APP_INSTALLATION_ID" "GH_APP_PRIVATE_KEY=secretref:$JOB_SECRET_NAME")
  metadata+=("applicationID=$GITHUB_APP_ID" "installationID=$GITHUB_APP_INSTALLATION_ID")
  auth="appKey=$JOB_SECRET_NAME"
else
  env_vars+=("GH_PAT=secretref:$JOB_SECRET_NAME")
  auth="personalAccessToken=$JOB_SECRET_NAME"
fi

common=(
  --image "$ACR_SERVER/$IMAGE_REPOSITORY:$IMAGE_TAG"
  --cpu "$CPU" --memory "$MEMORY"
  --replica-timeout "$REPLICA_TIMEOUT"
  --min-executions "$MIN_EXECUTIONS" --max-executions "$MAX_EXECUTIONS"
  --polling-interval "$POLLING_INTERVAL"
  --scale-rule-name github-runner --scale-rule-type github-runner
  --scale-rule-metadata "${metadata[@]}"
  --scale-rule-auth "$auth"
)

if az containerapp job show -n "$JOB_NAME" -g "$RESOURCE_GROUP" -o none 2>/dev/null; then
  log "Updating job $JOB_NAME"
  az containerapp job secret set -n "$JOB_NAME" -g "$RESOURCE_GROUP" --secrets "$secret" -o none
  az containerapp job update -n "$JOB_NAME" -g "$RESOURCE_GROUP" "${common[@]}" \
    --replace-env-vars "${env_vars[@]}" -o none
else
  log "Creating job $JOB_NAME"
  az containerapp job create -n "$JOB_NAME" -g "$RESOURCE_GROUP" \
    --environment "$ENVIRONMENT_NAME" \
    --workload-profile-name Consumption \
    --trigger-type Event \
    --replica-retry-limit 0 --replica-completion-count 1 --parallelism 1 \
    --mi-user-assigned "$IDENTITY_ID" \
    --registry-server "$ACR_SERVER" --registry-identity "$IDENTITY_ID" \
    --secrets "$secret" \
    --env-vars "${env_vars[@]}" \
    "${common[@]}" -o none
fi

log "Done"
if [[ "${RUNNER_NO_DEFAULT_LABELS:-false}" == "true" ]]; then
  info "Runner labels: $RUNNER_LABELS   ->   runs-on: [${RUNNER_LABELS//,/, }]"
else
  info "Runner labels: self-hosted,linux,x64${RUNNER_LABELS:+,$RUNNER_LABELS}   ->   runs-on: [self-hosted${RUNNER_LABELS:+, ${RUNNER_LABELS//,/, }}]"
fi
info "More runner jobs (one per image): one config file each, same environment - see docs/using-runners.md"
