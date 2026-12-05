#!/bin/sh
# Builds "ListenBrainz Scrobbler.app". Pass --install to copy it to ~/Applications.
# SIGN_IDENTITY names a code-signing certificate; the default ad-hoc signature changes on
# every build, which makes macOS ask for Automation and Keychain access again.
set -eu
cd "$(dirname "$0")/.."

NAME="ListenBrainz Scrobbler"
BINARY="ListenBrainzScrobbler"
IDENTIFIER="io.github.nge.listenbrainz-scrobbler.app"
OUT="build/$NAME.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/$BINARY"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS"
cp "$BIN" "$OUT/Contents/MacOS/$BINARY"

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$IDENTIFIER</string>
  <key>CFBundleExecutable</key><string>$BINARY</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>ListenBrainz Scrobbler reads what Music is playing so it can submit your listens.</string>
</dict>
</plist>
PLIST

codesign --force --sign "${SIGN_IDENTITY:--}" --identifier "$IDENTIFIER" "$OUT"
echo "Built $OUT"

if [ "${1:-}" = "--install" ]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/$NAME.app"
    cp -R "$OUT" "$HOME/Applications/"
    echo "Installed to $HOME/Applications/$NAME.app"
fi
