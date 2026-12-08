#!/bin/bash
# Requires Xcode Command Line Tools:  xcode-select --install
# Usage:
#   ./build.sh [--universal] [--package] [--version <ver>]
set -euo pipefail
cd "$(dirname "$0")"

UNIVERSAL=false
PACKAGE=false
VERSION="1.0"

while [ $# -gt 0 ]; do
  case "$1" in
    --universal)
      UNIVERSAL=true
      shift
      ;;
    --package)
      PACKAGE=true
      shift
      ;;
    --version)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "Error: --version requires a value" >&2
        exit 1
      fi
      VERSION="${2#v}"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      echo "Usage: ./build.sh [--universal] [--package] [--version <ver>]" >&2
      exit 1
      ;;
  esac
done

APP="Devly.app"
BIN="$APP/Contents/MacOS/Devly"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

if [ "$UNIVERSAL" = true ]; then
  swiftc -O main.swift -o "${BIN}-arm64" -target arm64-apple-macos13.0
  swiftc -O main.swift -o "${BIN}-x86_64" -target x86_64-apple-macos13.0
  lipo -create -output "$BIN" "${BIN}-arm64" "${BIN}-x86_64"
  rm -f "${BIN}-arm64" "${BIN}-x86_64"
  ARCH_LABEL="universal"
else
  ARCH="$(uname -m)"
  swiftc -O main.swift -o "$BIN" -target "${ARCH}-apple-macos13.0"
  ARCH_LABEL="$ARCH"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Devly</string>
<key>CFBundleDisplayName</key><string>Devly</string>
<key>CFBundleIdentifier</key><string>com.local.stickybar</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Devly</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>${VERSION}</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Built $APP ($ARCH_LABEL, v$VERSION)"

if [ "$PACKAGE" = true ]; then
  DIST="dist"
  STAGE="$DIST/dmg-stage"
  ZIP_NAME="Devly-${ARCH_LABEL}.zip"
  DMG_NAME="Devly-${ARCH_LABEL}.dmg"

  rm -rf "$DIST"
  mkdir -p "$STAGE"

  ditto -c -k --keepParent "$APP" "$DIST/$ZIP_NAME"

  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Devly" -srcfolder "$STAGE" -ov -format UDZO "$DIST/$DMG_NAME" >/dev/null
  rm -rf "$STAGE"

  (cd "$DIST" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)
  echo "Packaged:"
  ls -lh "$DIST/$DMG_NAME" "$DIST/$ZIP_NAME" "$DIST/SHA256SUMS.txt"
else
  echo "Next: mv Devly.app /Applications && open /Applications/Devly.app"
fi
