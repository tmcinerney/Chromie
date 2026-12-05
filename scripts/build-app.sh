#!/usr/bin/env bash
# Builds build/Chromie.app.
# Usage: ./scripts/build-app.sh [debug|release] [version]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-release}"
VERSION="${2:-0.1.0}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.]+)?$ ]]; then
    echo "error: refusing unsafe version string: $VERSION" >&2
    exit 1
fi
APP="$ROOT/build/Chromie.app"

cd "$ROOT"

echo "Building Chromie ($MODE)..."
swift build -c "$MODE" --package-path app

BIN_DIR="$(swift build -c "$MODE" --package-path app --show-bin-path)"
BIN="$BIN_DIR/Chromie"
[[ -f "$BIN" ]] || { echo "Binary not found at $BIN" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Chromie"
rm -rf "$APP/Contents/Resources/Chromie_Chromie.bundle"
cp -R "$BIN_DIR/Chromie_Chromie.bundle" "$APP/Contents/Resources/"
cp "$ROOT/app/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null || true
rm -rf "$APP/Contents/Resources/Chromie-addon"
mkdir -p "$APP/Contents/Resources/Chromie-addon"
cp -R "$ROOT/addon/Chromie" "$APP/Contents/Resources/Chromie-addon/Chromie"

sed -e "s/@VERSION@/${VERSION}/" "$ROOT/app/Info.plist.template" > "$APP/Contents/Info.plist"

echo "Built $APP (version $VERSION, mode $MODE)"
