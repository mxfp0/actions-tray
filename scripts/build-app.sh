#!/bin/bash
# Builds a universal ActionsTray.app into build/.
# Usage: scripts/build-app.sh [--install]    (VERSION=1.2.0 sets the bundle version)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.0.0}"
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-}"

if [[ -n "$SPARKLE_PUBLIC_ED_KEY" || -n "$SPARKLE_FEED_URL" ]]; then
    if [[ ! "$SPARKLE_PUBLIC_ED_KEY" =~ ^[A-Za-z0-9+/]{43}=$ || "$SPARKLE_FEED_URL" != https://* ]]; then
        echo "Set both SPARKLE_PUBLIC_ED_KEY (a base64 EdDSA public key) and SPARKLE_FEED_URL (HTTPS)." >&2
        exit 1
    fi
fi

ARCHS=(--arch arm64 --arch x86_64)
# SwiftPM links through `clang --sysroot`, which records the deployment target as the SDK version.
# That puts SwiftUI in compatibility mode, where the MenuBarExtra window never shrinks.
SDK_FLAGS=(-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$(xcrun --show-sdk-path)")

swift build -c release "${ARCHS[@]}" "${SDK_FLAGS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)/ActionsTray"
SPARKLE=.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework
APP=build/ActionsTray.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/ActionsTray"
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/ActionsTray"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
if [[ -n "$SPARKLE_PUBLIC_ED_KEY" ]]; then
    /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $SPARKLE_PUBLIC_ED_KEY" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :SUFeedURL string $SPARKLE_FEED_URL" "$APP/Contents/Info.plist"
fi

FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
for component in "$FRAMEWORK/Versions/Current/XPCServices/"*.xpc \
    "$FRAMEWORK/Versions/Current/Autoupdate" "$FRAMEWORK/Versions/Current/Updater.app" \
    "$FRAMEWORK/Versions/Current"; do
    codesign --force --sign - "$component"
done
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x ActionsTray || true
    rm -rf /Applications/ActionsTray.app
    cp -R "$APP" /Applications/
    open /Applications/ActionsTray.app
    echo "Installed /Applications/ActionsTray.app"
else
    echo "Built $APP ($VERSION)"
fi
