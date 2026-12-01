#!/usr/bin/env bash
# Inputs (env): VERSION (Chrome for Testing version), CHROMIUM_REVISION, CHROMIUM_URL, CHROMEDRIVER_URL, DESTDIR
set -euo pipefail
curl -fsSL --retry 3 -o /tmp/chromium.zip "$CHROMIUM_URL"
curl -fsSL --retry 3 -o /tmp/chromedriver.zip "$CHROMEDRIVER_URL"

mkdir -p "$DESTDIR/opt/chromium" "$DESTDIR/usr/local/bin"
unzip -q /tmp/chromium.zip -d "$DESTDIR/opt/chromium"                # -> chrome-linux/
unzip -q /tmp/chromedriver.zip -d /tmp/cd
mv /tmp/cd/chromedriver-linux64 "$DESTDIR/opt/chromedriver"
echo "$CHROMIUM_REVISION" > "$DESTDIR/opt/chromium/REVISION"

# Wrapper: always add the container-safe flags from $CHROMIUM_FLAGS
cat > "$DESTDIR/usr/local/bin/chromium" <<'WRAP'
#!/usr/bin/env bash
# shellcheck disable=SC2086 # CHROMIUM_FLAGS is intentionally word-split
exec /opt/chromium/chrome-linux/chrome ${CHROMIUM_FLAGS:-} "$@"
WRAP
chmod 755 "$DESTDIR/usr/local/bin/chromium"
ln -s chromium "$DESTDIR/usr/local/bin/chromium-browser"
ln -s /opt/chromedriver/chromedriver "$DESTDIR/usr/local/bin/chromedriver"
rm -rf /tmp/chromium.zip /tmp/chromedriver.zip /tmp/cd
