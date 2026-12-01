#!/usr/bin/env bash
# Registers an ephemeral GitHub Actions runner, runs exactly one job, then exits
# (which ends the Container Apps job execution).
#
# Required environment variables:
#   AUTH_MODE                 "app" (default) or "pat"
#   GH_APP_ID                 GitHub App ID                       (app)
#   GH_APP_INSTALLATION_ID    Installation ID of the App          (app)
#   GH_APP_PRIVATE_KEY        App private key, PEM contents       (app, Key Vault-backed secret)
#   GH_PAT                    Personal access token               (pat, Key Vault-backed secret)
#   GH_OWNER                  Organization or user that owns the repo
#   RUNNER_SCOPE              "repo" or "org"
#   GH_REPO                   Repository name (required when RUNNER_SCOPE=repo)
# Optional:
#   GH_URL                    default https://github.com          (GHES: https://ghes.example.com)
#   GH_API_URL                default https://api.github.com      (GHES: https://ghes.example.com/api/v3)
#   RUNNER_LABELS             extra comma-separated labels (self-hosted,linux,x64 are added unless RUNNER_NO_DEFAULT_LABELS=true)
#   RUNNER_NO_DEFAULT_LABELS  "true": register with RUNNER_LABELS only (specialised runner, `runs-on: <label>`)
#   RUNNER_GROUP              runner group (org scope only)
#   RUNNER_NAME_PREFIX        default "aca"
set -euo pipefail

log() { echo "[entrypoint] $*"; }
die() { echo "[entrypoint] ERROR: $*" >&2; exit 1; }

AUTH_MODE="${AUTH_MODE:-app}"
: "${GH_OWNER:?GH_OWNER is required}"
RUNNER_SCOPE="${RUNNER_SCOPE:-repo}"
GH_URL="${GH_URL:-https://github.com}"
GH_API_URL="${GH_API_URL:-https://api.github.com}"
GH_URL="${GH_URL%/}"
GH_API_URL="${GH_API_URL%/}"

case "$RUNNER_SCOPE" in
  repo)
    : "${GH_REPO:?GH_REPO is required when RUNNER_SCOPE=repo}"
    REG_TOKEN_URL="$GH_API_URL/repos/$GH_OWNER/$GH_REPO/actions/runners/registration-token"
    RUNNER_URL="$GH_URL/$GH_OWNER/$GH_REPO"
    ;;
  org)
    REG_TOKEN_URL="$GH_API_URL/orgs/$GH_OWNER/actions/runners/registration-token"
    RUNNER_URL="$GH_URL/$GH_OWNER"
    ;;
  *) die "RUNNER_SCOPE must be 'repo' or 'org' (got '$RUNNER_SCOPE')" ;;
esac

gh_post() { # $1=bearer token, $2=url
  curl -fsSL -X POST \
    -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer $1" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "$2"
}

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

if [[ "$AUTH_MODE" == "app" ]]; then
  : "${GH_APP_ID:?GH_APP_ID is required}"
  : "${GH_APP_INSTALLATION_ID:?GH_APP_INSTALLATION_ID is required}"
  : "${GH_APP_PRIVATE_KEY:?GH_APP_PRIVATE_KEY is required}"

  # 1) GitHub App JWT (RS256, valid 9 minutes, backdated 60s for clock skew)
  now=$(date +%s)
  header=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
  payload=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$GH_APP_ID" | b64url)
  keyfile=$(mktemp)
  chmod 600 "$keyfile"
  printf '%s\n' "$GH_APP_PRIVATE_KEY" > "$keyfile"
  signature=$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$keyfile" -binary | b64url)
  rm -f "$keyfile"
  jwt="$header.$payload.$signature"

  # 2) Installation access token (valid 1h)
  log "Requesting installation token for app $GH_APP_ID / installation $GH_APP_INSTALLATION_ID"
  api_token=$(gh_post "$jwt" "$GH_API_URL/app/installations/$GH_APP_INSTALLATION_ID/access_tokens" | jq -r '.token')
  [[ -n "$api_token" && "$api_token" != "null" ]] || die "could not obtain installation token"
elif [[ "$AUTH_MODE" == "pat" ]]; then
  : "${GH_PAT:?GH_PAT is required when AUTH_MODE=pat}"
  api_token="$GH_PAT"
else
  die "AUTH_MODE must be 'app' or 'pat' (got '$AUTH_MODE')"
fi

# 3) Short-lived runner registration token
log "Requesting runner registration token ($RUNNER_SCOPE scope: $RUNNER_URL)"
reg_token=$(gh_post "$api_token" "$REG_TOKEN_URL" | jq -r '.token')
[[ -n "$reg_token" && "$reg_token" != "null" ]] || die "could not obtain registration token"

# Don't leak credentials into workflow steps (they inherit the runner's environment).
unset GH_APP_PRIVATE_KEY GH_PAT jwt api_token

args=(
  --url "$RUNNER_URL"
  --token "$reg_token"
  --name "${RUNNER_NAME_PREFIX:-aca}-$(hostname)"
  --work _work
  --unattended
  --ephemeral
  --disableupdate
  --replace
)
[[ -n "${RUNNER_LABELS:-}" ]] && args+=(--labels "$RUNNER_LABELS")
if [[ "${RUNNER_NO_DEFAULT_LABELS:-false}" == "true" ]]; then
  [[ -n "${RUNNER_LABELS:-}" ]] || die "RUNNER_NO_DEFAULT_LABELS=true requires RUNNER_LABELS"
  args+=(--no-default-labels)
fi
if [[ -n "${RUNNER_GROUP:-}" ]]; then
  [[ "$RUNNER_SCOPE" == "org" ]] || die "RUNNER_GROUP is only supported with RUNNER_SCOPE=org"
  args+=(--runnergroup "$RUNNER_GROUP")
fi

log "Configuring runner"
./config.sh "${args[@]}"
unset reg_token

log "Starting runner (ephemeral: exits after one job)"
exec ./run.sh
