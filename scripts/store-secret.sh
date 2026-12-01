#!/usr/bin/env bash
# Uploads the GitHub credential to Key Vault (KEY_VAULT_SECRET_NAME).
#   AUTH_MODE=app: reads the .pem from GITHUB_APP_PRIVATE_KEY_FILE (or first argument). After the
#                  upload is verified (Key Vault copy has the same public key), the local .pem is
#                  deleted - Key Vault is the only copy. Pass --keep to keep the local file.
#   AUTH_MODE=pat: reads the token from $GITHUB_PAT, or prompts for it (input hidden)
# Re-run to rotate; the job uses a versionless reference and picks up the new value
# (Container Apps refreshes Key Vault references periodically; new executions get it).
source "$(dirname "$0")/lib.sh"
require az
load_config
require_vars KEY_VAULT_NAME

KEEP=false
args=()
for a in "$@"; do [[ "$a" == "--keep" ]] && KEEP=true || args+=("$a"); done

if [[ "$AUTH_MODE" == "app" ]]; then
  require openssl
  PEM="${args[0]:-${GITHUB_APP_PRIVATE_KEY_FILE:-}}"
  [[ -n "$PEM" && -f "$PEM" ]] || die "pass the .pem path as argument or set GITHUB_APP_PRIVATE_KEY_FILE"
  grep -q "PRIVATE KEY" "$PEM" || die "$PEM doesn't look like a PEM private key"
  log "Storing GitHub App private key in $KEY_VAULT_NAME/$KEY_VAULT_SECRET_NAME"
  az keyvault secret set --vault-name "$KEY_VAULT_NAME" --name "$KEY_VAULT_SECRET_NAME" \
    --file "$PEM" --content-type "application/x-pem-file" -o none

  fingerprint() { openssl pkey -pubout 2>/dev/null | openssl sha256; }
  local_fp=$(fingerprint < "$PEM")
  vault_fp=$(az keyvault secret show --vault-name "$KEY_VAULT_NAME" --name "$KEY_VAULT_SECRET_NAME" \
    --query value -o tsv | fingerprint)
  [[ -n "$local_fp" && "$local_fp" == "$vault_fp" ]] || die "verification failed: Key Vault copy differs from $PEM (local file kept)"
  info "Verified: Key Vault copy matches the local key"

  if [[ "$KEEP" == "true" ]]; then
    warn "--keep: local key left at $PEM - delete it when no longer needed"
  else
    rm -P "$PEM" 2>/dev/null || rm -f "$PEM"
    rmdir "$(dirname "$PEM")" 2>/dev/null || true   # removes secrets/ if now empty
    info "Deleted local key $PEM (Key Vault is the only copy; to rotate, generate a new key in the App settings)"
  fi
else
  if [[ -z "${GITHUB_PAT:-}" ]]; then
    read -r -s -p "GitHub PAT: " GITHUB_PAT; echo
  fi
  [[ -n "$GITHUB_PAT" ]] || die "empty PAT"
  log "Storing GitHub PAT in $KEY_VAULT_NAME/$KEY_VAULT_SECRET_NAME"
  # pass via stdin-like temp file so the token doesn't show up in the process list
  tmp=$(mktemp); chmod 600 "$tmp"; printf '%s' "$GITHUB_PAT" > "$tmp"
  az keyvault secret set --vault-name "$KEY_VAULT_NAME" --name "$KEY_VAULT_SECRET_NAME" --file "$tmp" -o none
  rm -f "$tmp"
fi
info "Done."
