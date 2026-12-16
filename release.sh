#!/bin/bash
# Builds a release of TradeEngage Graft and packages it. Run by the release
# workflow on a v* tag; SPARKLE_PRIVATE_KEY must hold the update-signing key.
#
#   dist/TradeEngage-Graft-<version>.zip   what Sparkle installs
#   dist/TradeEngage-Graft.dmg             what people download
#   site/public/appcast.xml                the signed update feed, with this release added
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST="$ROOT/dist"
APP="$ROOT/build.noindex/TradeEngage Graft.app"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
TAG="v$VERSION"
FEED_SOURCE="$ROOT/site/public/appcast.xml"

[ -n "${SPARKLE_PRIVATE_KEY:-}" ] || { echo "SPARKLE_PRIVATE_KEY is not set." >&2; exit 1; }
echo "TradeEngage Graft $VERSION"

# The release workflow runs the suites in a job of their own, beside this one,
# and publishes only when both pass.
if [ -z "${GRAFT_TESTS_ELSEWHERE:-}" ]; then
    "$ROOT/test.sh" >/dev/null
    echo "tests passed"
fi

# No Developer ID: the app is ad-hoc signed and people allow it once in
# System Settings. Updates are still verified against the EdDSA key.
GRAFT_SIGNING_IDENTITY="-" GRAFT_UNIVERSAL=1 "$ROOT/build.sh" >/dev/null
for binary in "$APP/Contents/MacOS/ClaudeGraft" "$APP/Contents/Resources/graft-launch" \
    "$APP/Contents/Resources/graft-relay"; do
    for arch in arm64 x86_64; do
        lipo -archs "$binary" | grep -qw "$arch" || { echo "$(basename "$binary") lacks $arch." >&2; exit 1; }
    done
done
STAMPED="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[ "$STAMPED" = "$VERSION" ] || { echo "bundle says $STAMPED, VERSION says $VERSION." >&2; exit 1; }
codesign --verify --deep --strict "$APP"
echo "built and verified $VERSION, arm64 + x86_64"

rm -rf "$DIST"
mkdir -p "$DIST/sparkle"
ZIP="$DIST/sparkle/TradeEngage-Graft-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

# A disk image is copied rather than unzipped, so nothing can drop the
# framework's symlinks on the way.
DMG="$DIST/TradeEngage-Graft.dmg"
STAGE="$(mktemp -d)/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/TradeEngage Graft.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "TradeEngage Graft" -srcfolder "$STAGE" -ov -format UDZO -quiet "$DMG"
rm -rf "$(dirname "$STAGE")"
MOUNT="$(hdiutil attach "$DMG" -nobrowse -readonly | sed -n 's|.*\(/Volumes/.*\)|\1|p')"
codesign --verify --deep --strict "$MOUNT/TradeEngage Graft.app" || { hdiutil detach "$MOUNT" -quiet; exit 1; }
hdiutil detach "$MOUNT" -quiet
echo "packaged $ZIP and $DMG"

# Every earlier entry is kept: the feed is seeded with the live one.
FEED="$DIST/sparkle/appcast.xml"
BEFORE=0
if [ -f "$FEED_SOURCE" ] && grep -q "<item>" "$FEED_SOURCE"; then
    cp "$FEED_SOURCE" "$FEED"
    BEFORE="$(grep -c "<item>" "$FEED")"
fi
printf '%s' "$SPARKLE_PRIVATE_KEY" | "$ROOT/vendor/bin/generate_appcast" \
    --ed-key-file - \
    --maximum-versions 0 \
    --download-url-prefix "https://github.com/TradeEngage/graft/releases/download/$TAG/" \
    --link "https://tradeengage-graft.vercel.app/" \
    -o "$FEED" "$DIST/sparkle"

AFTER="$(grep -c "<item>" "$FEED")"
[ "$AFTER" -eq "$((BEFORE + 1))" ] || { echo "the feed went $BEFORE -> $AFTER entries." >&2; exit 1; }
ENTRY="$(awk -v zip="TradeEngage-Graft-$VERSION.zip" '
    /<item>/ { block = ""; inside = 1 }
    inside { block = block $0 "\n" }
    /<\/item>/ { if (inside && index(block, zip)) printf "%s", block; inside = 0 }' "$FEED")"
grep -q 'sparkle:edSignature="[^"]' <<< "$ENTRY" || { echo "the $VERSION entry is unsigned." >&2; exit 1; }
grep -q "length=\"$(stat -f %z "$ZIP")\"" <<< "$ENTRY" || { echo "the $VERSION entry describes another zip." >&2; exit 1; }
# SURequireSignedFeed is on, so an unsigned feed would stop every update.
grep -q "sparkle-signatures" "$FEED" || { echo "the feed itself is unsigned." >&2; exit 1; }
cp "$FEED" "$FEED_SOURCE"
echo "feed signed with $VERSION added"
