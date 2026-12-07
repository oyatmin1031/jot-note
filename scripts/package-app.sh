#!/usr/bin/env bash
set -euo pipefail

# Usage: scripts/package-app.sh [--debug]
#
# Optional environment:
#   VERSION                X.Y.Z written to Info.plist (default: 1.0.0)
#   SPARKLE_PUBLIC_ED_KEY  Turns on auto-update. Without it the app never checks for updates.
#   SPARKLE_FEED_URL       Appcast URL (default: this repository's latest release)
#   CODESIGN_IDENTITY      Developer ID identity (default: "-", ad-hoc)

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${VERSION:-1.0.0}"
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-https://github.com/oyatmin1031/jot-note/releases/latest/download/appcast.xml}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: VERSION must look like 1.2.3, got '$VERSION'" >&2
    exit 1
fi

CONFIG="release"
if [[ "${1:-}" == "--debug" ]]; then
    CONFIG="debug"
fi

BUILD_ARGS=(-c "$CONFIG")
if [[ -n "${SWIFTPM_DISABLE_SANDBOX:-}" ]]; then
    BUILD_ARGS+=(--disable-sandbox)
fi
if [[ -n "${SWIFTPM_CACHE_PATH:-}" ]]; then
    BUILD_ARGS+=(--cache-path "$SWIFTPM_CACHE_PATH")
fi

swift build "${BUILD_ARGS[@]}" --product JotNote
BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BINARY="$BIN_PATH/JotNote"

if [[ ! -f "$BINARY" ]]; then
    echo "error: built binary not found at $BINARY" >&2
    exit 1
fi

APP_DIR="$ROOT_DIR/dist/JotNote.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
SPARKLE="$FRAMEWORKS_DIR/Sparkle.framework"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"

cp "$BINARY" "$MACOS_DIR/JotNote"
chmod +x "$MACOS_DIR/JotNote"
cp THIRD_PARTY_LICENSES.txt "$RESOURCES_DIR/"

# ditto keeps the framework's symlinks. Only sandboxed apps use Sparkle's XPC services.
ditto "$BIN_PATH/Sparkle.framework" "$SPARKLE"
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>JotNote</string>
    <key>CFBundleExecutable</key>
    <string>JotNote</string>
    <key>CFBundleIdentifier</key>
    <string>com.jotnote.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>JotNote</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

if [[ -n "$SPARKLE_PUBLIC_ED_KEY" ]]; then
    plutil -insert SUFeedURL -string "$SPARKLE_FEED_URL" "$CONTENTS_DIR/Info.plist"
    plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_ED_KEY" "$CONTENTS_DIR/Info.plist"
    plutil -insert SUEnableAutomaticChecks -bool YES "$CONTENTS_DIR/Info.plist"
fi

SIGN_ARGS=(--force --sign "$CODESIGN_IDENTITY")
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    # Notarization needs the hardened runtime. An ad-hoc app must not use it:
    # library validation would then refuse to load Sparkle.framework.
    SIGN_ARGS+=(--options runtime --timestamp)
fi

# Sign nested code from the inside out.
codesign "${SIGN_ARGS[@]}" "$SPARKLE/Versions/B/Autoupdate"
codesign "${SIGN_ARGS[@]}" "$SPARKLE/Versions/B/Updater.app"
codesign "${SIGN_ARGS[@]}" "$SPARKLE"
codesign "${SIGN_ARGS[@]}" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "Packaged $APP_DIR ($CONFIG)"
