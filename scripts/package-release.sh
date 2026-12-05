#!/usr/bin/env bash
# Universal build, optional Developer ID signing + notarization, DMG packaging.
#
# Env:
#   CODESIGN_IDENTITY  "Developer ID Application: Name (TEAMID)"; default "-" (ad-hoc)
#   NOTARY_PROFILE     notarytool keychain profile (see scripts/setup-notarization.sh)
#   ENTITLEMENTS       optional entitlements plist
#
# Usage: ./scripts/package-release.sh <version>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-0.1.0}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.]+)?$ ]]; then
    echo "error: refusing unsafe version string: $VERSION" >&2
    exit 1
fi
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
ENTITLEMENTS="${ENTITLEMENTS:-}"
OUT="$ROOT/build/release-$VERSION"
APP="$ROOT/build/Chromie.app"
DMG="$OUT/Chromie-$VERSION-macOS.dmg"

cd "$ROOT"

if [[ "$SIGN_IDENTITY" != "-" && -z "$NOTARY_PROFILE" ]]; then
    echo "error: CODESIGN_IDENTITY is set but NOTARY_PROFILE is empty; refusing to ship an unnotarized signed build" >&2
    exit 1
fi

echo "==> Building universal binary"
swift build -c release --arch arm64 --scratch-path app/.build/arm64 --package-path app
swift build -c release --arch x86_64 --scratch-path app/.build/x86_64 --package-path app
ARM_BIN="$ROOT/app/.build/arm64/release/Chromie"
X86_BIN="$ROOT/app/.build/x86_64/release/Chromie"
UNIVERSAL="$(mktemp -t chromie-universal)"
lipo -create "$ARM_BIN" "$X86_BIN" -output "$UNIVERSAL"
lipo -info "$UNIVERSAL"

rm -rf "$APP" "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT"

cp "$UNIVERSAL" "$APP/Contents/MacOS/Chromie"
rm -f "$UNIVERSAL"
chmod +x "$APP/Contents/MacOS/Chromie"
rm -rf "$APP/Contents/Resources/Chromie_Chromie.bundle"
cp -R "$(dirname "$ARM_BIN")/Chromie_Chromie.bundle" "$APP/Contents/Resources/"
cp "$ROOT/app/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$APP/Contents/Resources/Chromie-addon"
mkdir -p "$APP/Contents/Resources/Chromie-addon"
cp -R "$ROOT/addon/Chromie" "$APP/Contents/Resources/Chromie-addon/Chromie"

sed -e "s/@VERSION@/${VERSION}/" "$ROOT/app/Info.plist.template" > "$APP/Contents/Info.plist"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
    echo "==> Signing with $SIGN_IDENTITY (hardened runtime)"
    if [[ -z "$ENTITLEMENTS" && -f "$ROOT/app/Chromie.entitlements" ]]; then
        ENTITLEMENTS="$ROOT/app/Chromie.entitlements"
    fi
    SIGN_ARGS=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
    [[ -n "$ENTITLEMENTS" ]] && SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
    codesign "${SIGN_ARGS[@]}" "$APP"
    codesign --verify --deep --strict --verbose=2 "$APP"
else
    echo "==> Ad-hoc signing (set CODESIGN_IDENTITY for a distributable build)"
    codesign --force --deep --sign - "$APP"
fi

if [[ "$SIGN_IDENTITY" != "-" && -n "$NOTARY_PROFILE" ]]; then
    echo "==> Notarizing the .app (ticket for offline Gatekeeper)"
    APP_ZIP="$OUT/Chromie.zip"
    ditto -c -k --keepParent "$APP" "$APP_ZIP"
    xcrun notarytool submit "$APP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    spctl --assess --type exec -vv "$APP"
    rm -f "$APP_ZIP"
fi

echo "==> Packaging DMG"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Chromie $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

if [[ "$SIGN_IDENTITY" != "-" ]]; then
    echo "==> Signing DMG"
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    codesign --verify --verbose=2 "$DMG"
fi

if [[ "$SIGN_IDENTITY" != "-" && -n "$NOTARY_PROFILE" ]]; then
    echo "==> Notarizing"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
fi

( cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" )

echo "==> Done: $DMG"
cat "$DMG.sha256"
