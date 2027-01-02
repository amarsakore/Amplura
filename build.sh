#!/bin/zsh
# Builds Amplura.app into ./build (no Xcode project needed, the Command Line Tools are enough).
# AMPLURA_ID, AMPLURA_NAME and AMPLURA_SCHEME make a test copy with its own settings and
# permissions, to run next to the real one.
set -euo pipefail
cd "${0:A:h}"

ID=${AMPLURA_ID:-app.amplura.mac}
NAME=${AMPLURA_NAME:-Amplura}
APP=build/$NAME.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Universal binary. macOS 14.2 is the first with the process taps the booster uses.
for arch in arm64 x86_64; do
    rm -f "build/Amplura-$arch"
    swiftc -O -swift-version 5 \
        -target "$arch-apple-macos14.2" \
        -framework IOBluetooth -framework CoreBluetooth -framework SwiftUI -framework Carbon -framework ServiceManagement -framework UserNotifications -framework CoreAudio -framework AudioToolbox \
        Sources/*.swift Sources/Brands/*.swift Sources/Sound/*.swift -o "build/Amplura-$arch"
done
lipo -create build/Amplura-arm64 build/Amplura-x86_64 -output "$APP/Contents/MacOS/Amplura"
rm build/Amplura-arm64 build/Amplura-x86_64
cp tools/Amplura.icns "$APP/Contents/Resources/AppIcon.icns"
# The licence and the notices have to come with every copy of the app.
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleExecutable</key><string>Amplura</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>3.7.1</string>
    <key>CFBundleVersion</key><string>31</string>
    <key>LSMinimumSystemVersion</key><string>14.2</string>
    <key>LSUIElement</key><true/>
    <!-- Hands memory out sparingly. Not documented by Apple; where it's unknown it does nothing. -->
    <key>LSEnvironment</key><dict><key>MallocSpaceEfficient</key><string>1</string></dict>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Amplura talks to your earbuds to switch noise cancellation, equalizer, and settings.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Amplura changes what your Mac plays: louder, softer, equalized or on another output. The sound never leaves your Mac.</string>
    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>$ID</string>
        <key>CFBundleURLSchemes</key><array><string>${AMPLURA_SCHEME:-amplura}</string></array>
    </dict></array>
</dict>
</plist>
PLIST

# Amplura's own certificate, by its SHA-1. macOS knows the app by it, so the permissions stay after an update.
# Only the maintainer has its key. Other copies are signed ad hoc: they work the same, but macOS asks for the
# permissions again after each build.
CERTIFICATE=CC3457533A38ABB96D1F25E56416A33F0B45131C
# It's looked for in the login keychain itself: other tools sometimes take that one off the Mac's list.
KEYCHAIN=$(security login-keychain | sed 's/^ *"//; s/"$//')
if [[ "$(security find-identity -p codesigning "$KEYCHAIN")" == *$CERTIFICATE* ]]; then
    codesign --force --timestamp=none --keychain "$KEYCHAIN" --sign $CERTIFICATE "$APP"
    echo "Built $APP, signed with Amplura's certificate"
else
    codesign --force --sign - "$APP"
    echo "Built $APP, signed ad hoc (not for a release)"
fi
