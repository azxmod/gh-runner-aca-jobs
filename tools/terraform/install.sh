#!/usr/bin/env bash
# Inputs (env): VERSION, URL, SHA256, DESTDIR
set -euo pipefail
curl -fsSL --retry 3 -o /tmp/terraform.zip "$URL"
echo "$SHA256  /tmp/terraform.zip" | sha256sum -c -
mkdir -p /tmp/terraform && unzip -q /tmp/terraform.zip -d /tmp/terraform
install -D -m 0755 /tmp/terraform/terraform "$DESTDIR/usr/local/bin/terraform"
rm -rf /tmp/terraform /tmp/terraform.zip
