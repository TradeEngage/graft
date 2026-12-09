#!/bin/bash
# Installs TradeEngage Graft into /Applications and opens it.
#   curl -fsSL https://tradeengage-graft.vercel.app/install.sh | bash
set -euo pipefail
WORK="$(mktemp -d)"
trap 'hdiutil detach -quiet "$WORK/mnt" 2>/dev/null || true; rm -rf "$WORK"' EXIT
echo "Downloading TradeEngage Graft…"
curl -fsSL https://tradeengage-graft.vercel.app/download -o "$WORK/graft.dmg"
mkdir "$WORK/mnt"
hdiutil attach -nobrowse -readonly -quiet -mountpoint "$WORK/mnt" "$WORK/graft.dmg"
codesign --verify --deep --strict "$WORK/mnt/TradeEngage Graft.app"
ditto "$WORK/mnt/TradeEngage Graft.app" "/Applications/TradeEngage Graft.app"
open "/Applications/TradeEngage Graft.app"
echo "Done. TradeEngage Graft is in your menu bar."
