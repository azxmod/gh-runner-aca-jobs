#!/usr/bin/env bash
# Inputs (env): VERSION, CHROMIUM_REVISION
set -euo pipefail
missing=$(ldd /opt/chromium/chrome-linux/chrome | grep "not found" || true)
[[ -z "$missing" ]] || { echo "chromium: missing libraries:"; echo "$missing"; exit 1; }

chromium --version
major="${VERSION%%.*}"
chromedriver --version | grep -q "ChromeDriver $major\." || { echo "chromedriver: expected major $major"; exit 1; }

# Prove it really renders: headless DOM dump of a page built by JavaScript
# (stderr is kept for failures only - Chromium logs harmless D-Bus errors in containers)
log=$(mktemp)
out=$(timeout 120 chromium --headless=new --dump-dom \
  'data:text/html,<div id=x></div><script>document.getElementById("x").textContent="render"+"-ok"</script>' 2>"$log") || true
grep -q "render-ok" <<<"$out" || { echo "chromium: headless render failed"; echo "$out"; cat "$log"; exit 1; }
rm -f "$log"
echo "chromium ok (r$CHROMIUM_REVISION, chromedriver $VERSION)"
