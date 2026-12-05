#!/usr/bin/env bash
# Symlinks this repo's addon into a WoW AddOns folder (dev workflow).
# Usage: ./scripts/install-addon.sh ["/Applications/World of Warcraft/_forever_"]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLIENT="${1:-/Applications/World of Warcraft/_forever_}"
DEST="$CLIENT/Interface/AddOns/Chromie"

if [[ ! -d "$CLIENT/Interface/AddOns" ]]; then
    echo "WoW client not found at: $CLIENT" >&2
    exit 1
fi

if [[ -e "$DEST" && ! -L "$DEST" ]]; then
    echo "$DEST exists and is not a symlink; move it aside first." >&2
    exit 1
fi

ln -sfn "$ROOT/addon/Chromie" "$DEST"
echo "Linked $DEST -> $ROOT/addon/Chromie"
echo "Run /rl in game (or restart the client)."
