#!/usr/bin/env bash
# Prerequisite: creates an RBAC-enabled Key Vault for the GitHub App key / PAT
# and grants YOU "Key Vault Secrets Officer" so store-secret.sh can write to it. Safe to re-run.
source "$(dirname "$0")/lib.sh"
require az
load_config
require_vars KEY_VAULT_NAME KEY_VAULT_RESOURCE_GROUP LOCATION

log "Resource group $KEY_VAULT_RESOURCE_GROUP"
az group create -n "$KEY_VAULT_RESOURCE_GROUP" -l "$LOCATION" -o none

log "Key Vault $KEY_VAULT_NAME"
if az keyvault show -n "$KEY_VAULT_NAME" -g "$KEY_VAULT_RESOURCE_GROUP" -o none 2>/dev/null; then
  info "already exists"
else
  az keyvault create -n "$KEY_VAULT_NAME" -g "$KEY_VAULT_RESOURCE_GROUP" -l "$LOCATION" \
    --enable-rbac-authorization true -o none
fi

KV_ID=$(az keyvault show -n "$KEY_VAULT_NAME" --query id -o tsv)
ME=$(az ad signed-in-user show --query id -o tsv 2>/dev/null || true)
if [[ -n "$ME" ]]; then
  log "Granting you 'Key Vault Secrets Officer' on the vault"
  az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
    --role "Key Vault Secrets Officer" --scope "$KV_ID" -o none 2>/dev/null \
    || warn "could not assign the role (already assigned, or you lack permission)"
else
  warn "not signed in as a user; make sure your identity can write secrets to $KEY_VAULT_NAME"
fi
info "Next: scripts/store-secret.sh"
