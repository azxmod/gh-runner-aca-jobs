#!/usr/bin/env bash
# Inputs (env): VERSION, URL, SHA256, DESTDIR
# The package is self-contained (/opt/az + /usr/bin/az), so it's unpacked rather than apt-installed;
# that keeps it in the isolated stage like every other tool.
set -euo pipefail
curl -fsSL --retry 3 -o /tmp/azure-cli.deb "$URL"
echo "$SHA256  /tmp/azure-cli.deb" | sha256sum -c -
echo "azure-cli depends on: $(dpkg-deb -f /tmp/azure-cli.deb Depends)"
dpkg-deb -x /tmp/azure-cli.deb "$DESTDIR"
rm -f /tmp/azure-cli.deb
