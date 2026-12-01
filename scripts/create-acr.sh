#!/usr/bin/env bash
# Prerequisite: creates the Azure Container Registry that holds the runner image.
# Uses ACR_NAME / ACR_RESOURCE_GROUP / LOCATION from config.env. Safe to re-run.
# Usage: scripts/create-acr.sh [--sku Basic|Standard|Premium]
source "$(dirname "$0")/lib.sh"
require az
load_config
require_vars ACR_NAME ACR_RESOURCE_GROUP LOCATION

SKU="Basic"
[[ "${1:-}" == "--sku" ]] && SKU="${2:?--sku needs a value}"

log "Resource group $ACR_RESOURCE_GROUP"
az group create -n "$ACR_RESOURCE_GROUP" -l "$LOCATION" -o none

log "Container registry $ACR_NAME ($SKU)"
if az acr show -n "$ACR_NAME" -g "$ACR_RESOURCE_GROUP" -o none 2>/dev/null; then
  info "already exists"
else
  az acr create -n "$ACR_NAME" -g "$ACR_RESOURCE_GROUP" -l "$LOCATION" --sku "$SKU" \
    --admin-enabled false -o none
fi

# Container Apps pulls with a managed identity using ARM-audience tokens.
if [[ "$(az acr config authentication-as-arm show -r "$ACR_NAME" --query status -o tsv)" != "enabled" ]]; then
  log "Enabling ARM-audience token authentication"
  az acr config authentication-as-arm update -r "$ACR_NAME" --status enabled -o none
fi

info "Login server: $(az acr show -n "$ACR_NAME" --query loginServer -o tsv)"
info "Next: scripts/build-image.sh"
