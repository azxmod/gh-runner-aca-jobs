#!/usr/bin/env bash
# Inputs (env): VERSION, URL, SHA256, DESTDIR
# Same layout as the Microsoft packages: /opt/microsoft/powershell/<major>, pwsh on PATH.
set -euo pipefail
major="${VERSION%%.*}"
dir="/opt/microsoft/powershell/$major"
curl -fsSL --retry 3 -o /tmp/pwsh.tar.gz "$URL"
echo "$SHA256  /tmp/pwsh.tar.gz" | sha256sum -c -
mkdir -p "$DESTDIR$dir" "$DESTDIR/usr/local/bin"
tar -xzf /tmp/pwsh.tar.gz -C "$DESTDIR$dir"
chmod +x "$DESTDIR$dir/pwsh"
ln -sf "$dir/pwsh" "$DESTDIR/usr/local/bin/pwsh"
rm -f /tmp/pwsh.tar.gz
