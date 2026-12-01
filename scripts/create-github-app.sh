#!/usr/bin/env bash
# Creates a GitHub App for the runners using the GitHub App Manifest flow:
#   1. starts a one-shot local web server on http://localhost:$PORT
#   2. opens your browser on a pre-filled "Create GitHub App" page (permissions set, webhook off)
#   3. you click "Create GitHub App" (GitHub requires this human confirmation)
#   4. the script exchanges the returned code for the App ID + private key
#
# If KEY_VAULT_NAME is set, the private key goes straight to Key Vault (scripts/store-secret.sh,
# verified, then the temporary local copy is deleted). Otherwise it's left in secrets/<slug>.pem
# (git-ignored) for you to store later. Afterwards: install the App (link printed at the end)
# and set GITHUB_APP_ID in config.env.
#
# Usage: scripts/create-github-app.sh [--name <app-name>] [--port 8765]
# Owner, scope and GitHub URLs come from config.env (GITHUB_OWNER, RUNNER_SCOPE, GITHUB_URL, GITHUB_API_URL).
source "$(dirname "$0")/lib.sh"
require curl jq python3
load_config
require_vars GITHUB_OWNER RUNNER_SCOPE

APP_NAME="aca-runners-${GITHUB_OWNER}"
PORT=8765
while [[ $# -gt 0 ]]; do
  case "$1" in
    --name) APP_NAME="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    *) die "unknown argument: $1" ;;
  esac
done

# Is the owner a user or an organization? (decides where the App is created)
OWNER_TYPE=$(curl -fsSL "$GITHUB_API_URL/users/$GITHUB_OWNER" | jq -r '.type') || die "owner '$GITHUB_OWNER' not found"
if [[ "$OWNER_TYPE" == "Organization" ]]; then
  NEW_APP_URL="$GITHUB_URL/organizations/$GITHUB_OWNER/settings/apps/new"
else
  NEW_APP_URL="$GITHUB_URL/settings/apps/new"
  [[ "$RUNNER_SCOPE" == "repo" ]] || die "RUNNER_SCOPE=org requires GITHUB_OWNER to be an organization"
fi

# Least-privilege permissions per scope (see docs/github-app.md)
if [[ "$RUNNER_SCOPE" == "org" ]]; then
  PERMS='{"actions":"read","metadata":"read","organization_self_hosted_runners":"write"}'
else
  PERMS='{"actions":"read","metadata":"read","administration":"write"}'
fi

STATE=$(openssl rand -hex 16)
MANIFEST=$(jq -n \
  --arg name "$APP_NAME" \
  --arg url "$GITHUB_URL/$GITHUB_OWNER" \
  --arg redirect "http://localhost:$PORT/callback" \
  --argjson perms "$PERMS" \
  '{name: $name, url: $url, public: false,
    hook_attributes: {url: "https://example.invalid/unused", active: false},
    redirect_url: $redirect,
    default_permissions: $perms, default_events: []}')

CODE_FILE=$(mktemp)
log "Opening browser to create GitHub App '$APP_NAME' under $GITHUB_OWNER ($OWNER_TYPE)"
info "If the browser doesn't open, visit http://localhost:$PORT/"

# One-shot local server: "/" auto-posts the manifest to GitHub, "/callback" receives the code.
MANIFEST="$MANIFEST" NEW_APP_URL="$NEW_APP_URL" STATE="$STATE" PORT="$PORT" CODE_FILE="$CODE_FILE" \
python3 -I - <<'PY' &
import html, os, urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

manifest, target, state = os.environ["MANIFEST"], os.environ["NEW_APP_URL"], os.environ["STATE"]
code_file = os.environ["CODE_FILE"]

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, body):
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers(); self.wfile.write(body.encode())
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = urllib.parse.parse_qs(u.query)
        if u.path == "/":
            self._send(f"""<html><body onload="document.forms[0].submit()">
<form method="post" action="{html.escape(target)}?state={state}">
<input type="hidden" name="manifest" value="{html.escape(manifest)}">
<noscript><button>Continue to GitHub</button></noscript></form></body></html>""")
        elif u.path == "/callback":
            if q.get("state", [""])[0] != state or "code" not in q:
                self._send("<h3>Invalid callback (state mismatch).</h3>"); return
            open(code_file, "w").write(q["code"][0])
            self._send("<h3>GitHub App created. You can close this tab and return to the terminal.</h3>")
            raise KeyboardInterrupt
        else:
            self.send_response(404); self.end_headers()

srv = HTTPServer(("127.0.0.1", int(os.environ["PORT"])), H)
try:
    srv.serve_forever()
except KeyboardInterrupt:
    pass
PY
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null || true; rm -f "$CODE_FILE"' EXIT
sleep 1
if command -v open >/dev/null; then open "http://localhost:$PORT/"
elif command -v xdg-open >/dev/null; then xdg-open "http://localhost:$PORT/" >/dev/null 2>&1
fi

info "Waiting for you to click 'Create GitHub App' in the browser (Ctrl+C to abort)..."
wait "$SERVER_PID" || true
CODE=$(cat "$CODE_FILE")
[[ -n "$CODE" ]] || die "no code received"

log "Exchanging code for App credentials"
RESP=$(curl -fsSL -X POST -H "Accept: application/vnd.github+json" "$GITHUB_API_URL/app-manifests/$CODE/conversions")
APP_ID=$(jq -r '.id' <<<"$RESP")
SLUG=$(jq -r '.slug' <<<"$RESP")
mkdir -p "$REPO_ROOT/secrets"
PEM_FILE="$REPO_ROOT/secrets/$SLUG.pem"
(umask 077; jq -r '.pem' <<<"$RESP" > "$PEM_FILE")

log "GitHub App created"
info "App ID:       $APP_ID"
info "Slug:         $SLUG"

if [[ -n "${KEY_VAULT_NAME:-}" ]] && az keyvault show -n "$KEY_VAULT_NAME" -o none 2>/dev/null; then
  AUTH_MODE=app GITHUB_APP_PRIVATE_KEY_FILE="" "$REPO_ROOT/scripts/store-secret.sh" "$PEM_FILE" \
    || warn "storing the key failed; it's still at $PEM_FILE - run scripts/store-secret.sh $PEM_FILE"
  KEY_STORED=true
else
  info "Private key:  $PEM_FILE (Key Vault '$KEY_VAULT_NAME' not reachable - store it later)"
fi

echo
info "Next steps:"
if [[ "$RUNNER_SCOPE" == "repo" ]]; then
  info "  1. Install it on $GITHUB_OWNER/$GITHUB_REPO only: $GITHUB_URL/apps/$SLUG/installations/new"
else
  info "  1. Install it on the $GITHUB_OWNER organization: $GITHUB_URL/apps/$SLUG/installations/new"
fi
info "  2. In config.env set:  GITHUB_APP_ID=\"$APP_ID\""
[[ -n "${KEY_STORED:-}" ]] || info "  3. scripts/store-secret.sh $PEM_FILE"
