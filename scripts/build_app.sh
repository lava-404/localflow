
#!/usr/bin/env bash
# Builds LocalFlow.app (Apple Silicon) into ./dist
#
# Requirements: macOS 14+, full Xcode (not just Command Line Tools), Apple Silicon.
# Optional env:
#   CODESIGN_IDENTITY   signing identity (default "-" = ad-hoc).
#   SKIP_TESTS=1       skip the text-engine self-tests
set -euo pipefail
cd "$(dirname "$0")/.."

say() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || die "This script must run on macOS."
[[ "$(uname -m)" == "arm64" ]] || die "LocalFlow targets Apple Silicon (arm64). Intel Macs are not supported."
command -v xcodebuild >/dev/null || die "Xcode is required. Install it from the App Store, open it once, then run: sudo xcode-select -s /Applications/Xcode.app"
xcodebuild -version >/dev/null 2>&1 || die "Full Xcode is required (Command Line Tools alone cannot compile the Metal shaders used by MLX). Run: sudo xcode-select -s /Applications/Xcode.app"

if ! xcrun -sdk macosx metal -v >/dev/null 2>&1; then
  say "Metal compiler not found. On Xcode 26+ install it with: xcodebuild -downloadComponent MetalToolchain"
  die "Metal toolchain missing."
fi

if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  say "Running text-engine self-tests"
  swift run -c release localflow-selftest
fi

DERIVED=".build-xcode"

say "Resolving Xcode dependencies"
xcodebuild \
  -scheme LocalFlow \
  -resolvePackageDependencies \
  -derivedDataPath "$DERIVED"

say "Applying MLX tokenizer compatibility patch"

TOKENIZER="$DERIVED/SourcePackages/checkouts/mlx-swift-examples/Libraries/MLXLMCommon/Tokenizer.swift"

[[ -f "$TOKENIZER" ]] || die "MLX Tokenizer.swift not found at $TOKENIZER"

chmod u+w "$TOKENIZER"

if grep -q 'BinaryDistinctString("tokenizer_class")' "$TOKENIZER"; then
  say "MLX tokenizer patch already applied"
else
  python3 - "$TOKENIZER" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()

pattern = re.compile(
    r'(?m)^([ \t]*)var dictionary = tokenizerConfig\.dictionary\s*\n'
    r'\1dictionary\["tokenizer_class"\] = replacement\s*\n'
    r'\1return Config\(dictionary\)'
)

replacement = (
    r'\1var dictionary = tokenizerConfig.dictionary(or: [:])\n'
    r'\1dictionary[BinaryDistinctString("tokenizer_class")] = Config(replacement)\n'
    r'\1return Config(dictionary)'
)

updated, count = pattern.subn(replacement, text, count=1)

if count != 1:
    raise SystemExit(
        "ERROR: Could not find expected MLX tokenizer code. "
        "Dependency version may have changed."
    )

path.write_text(updated)
print("Patched MLX Tokenizer.swift successfully.")
PY
fi

say "Building (first build downloads and compiles dependencies, this can take several minutes)"

xcodebuild \
  -scheme LocalFlow \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED" \
  -skipPackagePluginValidation -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO \
  build | { command -v xcpretty >/dev/null && xcpretty || cat; }

PRODUCTS="$DERIVED/Build/Products/Release"
[[ -x "$PRODUCTS/LocalFlow" ]] || die "Build finished but $PRODUCTS/LocalFlow was not produced."

say "Assembling LocalFlow.app"

APP="dist/LocalFlow.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$PRODUCTS/LocalFlow" "$APP/Contents/MacOS/LocalFlow"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# SwiftPM resource bundles (MLX ships its compiled Metal shaders in one of them).
shopt -s nullglob
for b in "$PRODUCTS"/*.bundle; do
  cp -R "$b" "$APP/Contents/Resources/"
done
shopt -u nullglob

# MLX looks for "mlx.metallib" next to the executable first.
METALLIB="$(find "$PRODUCTS" -name 'default.metallib' -print -quit)"
[[ -n "$METALLIB" ]] || die "MLX Metal library (default.metallib) was not built. Is the Metal toolchain installed?"

cp "$METALLIB" "$APP/Contents/MacOS/mlx.metallib"

say "Signing (${CODESIGN_IDENTITY:--})"
codesign --force --deep --sign "${CODESIGN_IDENTITY:--}" "$APP"
codesign --verify --deep --strict "$APP" && say "Signature OK"

say "Creating archives"

rm -f dist/LocalFlow-macos-arm64.zip dist/LocalFlow.dmg

ditto -c -k --keepParent "$APP" dist/LocalFlow-macos-arm64.zip

hdiutil create \
  -quiet \
  -volname "LocalFlow" \
  -srcfolder "$APP" \
  -ov \
  -format UDZO \
  dist/LocalFlow.dmg

say "Done:"
echo "   $APP"
echo "   dist/LocalFlow-macos-arm64.zip"
echo "   dist/LocalFlow.dmg"
