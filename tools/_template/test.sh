#!/usr/bin/env bash
# Runs as the "runner" user in the final image during the build; a non-zero exit fails the build.
# Check the tool works, not just that it exists. Inputs (env): same as install.sh (no DESTDIR).
set -euo pipefail
/opt/example/bin/example --version | grep -q "$VERSION"
