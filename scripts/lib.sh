#!/usr/bin/env bash
# Shared helpers for scripts/*.sh. Source it; don't execute it.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$REPO_ROOT/config.env}"

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

require() { for c in "$@"; do command -v "$c" >/dev/null || die "'$c' is required but not installed"; done; }

load_config() {
  [[ -f "$CONFIG_FILE" ]] || die "config file not found: $CONFIG_FILE"
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"

  ACR_RESOURCE_GROUP="${ACR_RESOURCE_GROUP:-$RESOURCE_GROUP}"
  KEY_VAULT_RESOURCE_GROUP="${KEY_VAULT_RESOURCE_GROUP:-$RESOURCE_GROUP}"
  GITHUB_URL="${GITHUB_URL%/}"
  GITHUB_API_URL="${GITHUB_API_URL%/}"
  if [[ -z "${KEY_VAULT_SECRET_NAME:-}" ]]; then
    if [[ "${AUTH_MODE}" == "app" ]]; then KEY_VAULT_SECRET_NAME="github-app-private-key"; else KEY_VAULT_SECRET_NAME="github-pat"; fi
  fi
  # shellcheck disable=SC2034  # used by the scripts that source lib.sh
  if [[ "${AUTH_MODE}" == "app" ]]; then JOB_SECRET_NAME="github-app-key"; else JOB_SECRET_NAME="github-pat"; fi

  if [[ -n "${AZ_SUBSCRIPTION_ID:-}" ]]; then
    az account set --subscription "$AZ_SUBSCRIPTION_ID"
  fi
}

# Fail early with a list of every missing variable.
require_vars() {
  local missing=()
  for v in "$@"; do [[ -n "${!v:-}" ]] || missing+=("$v"); done
  ((${#missing[@]} == 0)) || die "set these in $CONFIG_FILE: ${missing[*]}"
}

validate_github_config() {
  require_vars GITHUB_OWNER RUNNER_SCOPE AUTH_MODE
  case "$RUNNER_SCOPE" in
    repo) require_vars GITHUB_REPO ;;
    org)  ;;
    *) die "RUNNER_SCOPE must be 'repo' or 'org'" ;;
  esac
  case "$AUTH_MODE" in
    app) require_vars GITHUB_APP_ID ;;
    pat) ;;
    *) die "AUTH_MODE must be 'app' or 'pat'" ;;
  esac
  [[ -z "${RUNNER_GROUP:-}" || "$RUNNER_SCOPE" == "org" ]] || die "RUNNER_GROUP requires RUNNER_SCOPE=org"
}

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# github_app_jwt <app-id> <pem-file>
github_app_jwt() {
  local app_id="$1" key="$2" now header payload sig
  now=$(date +%s)
  header=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
  payload=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$app_id" | b64url)
  sig=$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$key" -binary | b64url)
  printf '%s.%s.%s' "$header" "$payload" "$sig"
}

# Writes the App private key to a temp file (from GITHUB_APP_PRIVATE_KEY_FILE or Key Vault) and prints its path.
app_key_file() {
  if [[ -n "${GITHUB_APP_PRIVATE_KEY_FILE:-}" && -f "$GITHUB_APP_PRIVATE_KEY_FILE" ]]; then
    printf '%s' "$GITHUB_APP_PRIVATE_KEY_FILE"
    return
  fi
  local tmp
  tmp=$(mktemp)
  chmod 600 "$tmp"
  az keyvault secret show --vault-name "$KEY_VAULT_NAME" --name "$KEY_VAULT_SECRET_NAME" --query value -o tsv > "$tmp" \
    || die "could not read the App key from Key Vault $KEY_VAULT_NAME/$KEY_VAULT_SECRET_NAME (set GITHUB_APP_PRIVATE_KEY_FILE instead)"
  printf '%s' "$tmp"
}

# Prints the installation ID of the GitHub App for the configured owner/repo.
lookup_installation_id() {
  local key jwt url id
  key=$(app_key_file)
  jwt=$(github_app_jwt "$GITHUB_APP_ID" "$key")
  [[ "$key" == "${GITHUB_APP_PRIVATE_KEY_FILE:-}" ]] || rm -f "$key"
  if [[ "$RUNNER_SCOPE" == "repo" ]]; then
    url="$GITHUB_API_URL/repos/$GITHUB_OWNER/$GITHUB_REPO/installation"
  else
    url="$GITHUB_API_URL/orgs/$GITHUB_OWNER/installation"
  fi
  id=$(curl -fsSL -H "Accept: application/vnd.github+json" -H "Authorization: Bearer $jwt" \
         -H "X-GitHub-Api-Version: 2022-11-28" "$url" | jq -r '.id') \
    || die "GitHub App $GITHUB_APP_ID is not installed on $GITHUB_OWNER${GITHUB_REPO:+/$GITHUB_REPO} (or the key is wrong)"
  printf '%s' "$id"
}

image_ref() { printf '%s.azurecr.io/%s:%s' "$ACR_NAME" "$IMAGE_REPOSITORY" "$IMAGE_TAG"; }
