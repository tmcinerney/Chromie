#!/usr/bin/env bash
# One-time local setup for notarization credentials (stored in your login keychain).
#
# Requires a paid Apple Developer Program membership and a "Developer ID Application"
# certificate installed in the keychain (Xcode > Settings > Accounts > Manage Certificates,
# or create it at developer.apple.com > Certificates).
#
# Usage:
#   ./scripts/setup-notarization.sh <apple-id-email> <team-id> [profile-name]
#
# You will be prompted for an app-specific password:
#   https://appleid.apple.com/account/manage > Sign-In and Security > App-Specific Passwords
set -euo pipefail

APPLE_ID="${1:?usage: setup-notarization.sh <apple-id-email> <team-id> [profile-name]}"
TEAM_ID="${2:?usage: setup-notarization.sh <apple-id-email> <team-id> [profile-name]}"
PROFILE="${3:-Chromie-Notary}"

echo "Signing identities on this machine:"
security find-identity -v -p codesigning || true

echo
echo "Creating notarytool profile '$PROFILE' for team $TEAM_ID"
xcrun notarytool store-credentials "$PROFILE" \
    --apple-id "$APPLE_ID" \
    --team-id "$TEAM_ID" \
    --validate

echo
echo "Done. Release with:"
echo "  CODESIGN_IDENTITY='Developer ID Application: <Your Name> ($TEAM_ID)' \\"
echo "  NOTARY_PROFILE='$PROFILE' ./scripts/package-release.sh <version>"
