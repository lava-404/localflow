#!/usr/bin/env bash
# Runs the text-refinement engine tests. Works on macOS and Linux (only needs a Swift toolchain).
set -euo pipefail
cd "$(dirname "$0")/.."
swift run -c release localflow-selftest
