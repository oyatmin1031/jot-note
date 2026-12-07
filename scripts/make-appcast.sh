#!/usr/bin/env bash
set -euo pipefail

# Zips dist/JotNote.app and writes a signed appcast.xml for it, both in dist/release.
#
# Usage: SPARKLE_PRIVATE_KEY=... scripts/make-appcast.sh <download-url-prefix>

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DOWNLOAD_URL_PREFIX="${1:?usage: make-appcast.sh <download-url-prefix>}"
: "${SPARKLE_PRIVATE_KEY:?SPARKLE_PRIVATE_KEY is not set}"

APP="dist/JotNote.app"
RELEASE_DIR="dist/release"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"

rm -rf "$RELEASE_DIR"
mkdir -p "$RELEASE_DIR"
ditto -c -k --keepParent "$APP" "$RELEASE_DIR/JotNote-$VERSION.zip"

# The key goes through standard input so that it never shows up in a process list.
printf '%s' "$SPARKLE_PRIVATE_KEY" | .build/artifacts/sparkle/Sparkle/bin/generate_appcast \
    --ed-key-file - \
    --download-url-prefix "$DOWNLOAD_URL_PREFIX" \
    -o "$RELEASE_DIR/appcast.xml" \
    "$RELEASE_DIR"

# Installed apps reject an unsigned update, so never publish one.
if ! grep -q 'sparkle:edSignature=' "$RELEASE_DIR/appcast.xml"; then
    echo "error: the appcast has no EdDSA signature" >&2
    exit 1
fi
