#!/usr/bin/env bash
# Builds LocalFlow and installs it to /Applications, then launches it.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build_app.sh
echo "==> Installing to /Applications"
pkill -x LocalFlow 2>/dev/null || true
rm -rf /Applications/LocalFlow.app
cp -R dist/LocalFlow.app /Applications/LocalFlow.app
xattr -dr com.apple.quarantine /Applications/LocalFlow.app 2>/dev/null || true
open /Applications/LocalFlow.app
echo "==> LocalFlow is running (look for the waveform icon in the menu bar). Follow the Setup page to grant permissions and download a model."
