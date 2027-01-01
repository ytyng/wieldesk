#!/usr/bin/env bash
# Builds dist/Wieldesk.app.
#
# SwiftPM produces a bare executable, so the .app around it is assembled here,
# from packaging/, VERSION and the build time (SOURCE_DATE_EPOCH if set, else now).
#
#   scripts/make-app.sh
#   WIELDESK_SIGNING_IDENTITY="Developer ID Application: ..." scripts/make-app.sh
#
# Without WIELDESK_SIGNING_IDENTITY the bundle is signed ad hoc. An ad-hoc
# signature changes with every build, so macOS forgets the permission
# to control the Mac after rebuilding: remove the old Wieldesk entry in System
# Settings > Privacy & Security (see README, Permissions) and add the new build.
# With an identity it is signed as notarization requires.
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION=$(tr -d '[:space:]' < VERSION)
[ -n "$VERSION" ] || { echo "Error: VERSION is empty." >&2; exit 1; }

BUILT_AT="${SOURCE_DATE_EPOCH:-$(date +%s)}"
case "$BUILT_AT" in
  ''|*[!0-9]*|????????????*) echo "Error: the build time is not Unix seconds: $BUILT_AT" >&2; exit 1 ;;
esac

# Both architectures. The flags must be identical on both invocations:
# --show-bin-path answers for the flags it is given.
ARCHS=(--arch arm64 --arch x86_64)

# The finished bundle only appears once it is signed and verified.
FINAL="dist/Wieldesk.app"
APP="dist/.Wieldesk.app.partial"
rm -rf "$FINAL" "$APP"

echo "Building Wieldesk $VERSION (universal) ..."
swift build -c release --product wieldesk "${ARCHS[@]}"
BIN_PATH=$(swift build -c release "${ARCHS[@]}" --show-bin-path)

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH/wieldesk" "$APP/Contents/MacOS/wieldesk"
cp packaging/Resources/icon.icns "$APP/Contents/Resources/"

archs=$(lipo -archs "$APP/Contents/MacOS/wieldesk")
case "$archs" in
  *arm64*x86_64*|*x86_64*arm64*) ;;
  *) echo "Error: wieldesk is not universal: $archs" >&2; exit 1 ;;
esac

sed -e "s|<string>__VERSION__</string>|<string>${VERSION}</string>|g" \
  -e "s|<string>__BUILT_AT__</string>|<string>${BUILT_AT}</string>|g" \
  packaging/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
if grep -qE "<string>__(VERSION|BUILT_AT)__</string>" "$APP/Contents/Info.plist"; then
  echo "Error: a placeholder is still in the Info.plist." >&2
  exit 1
fi

IDENTITY="${WIELDESK_SIGNING_IDENTITY:--}"
if [ "$IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"

mv "$APP" "$FINAL"
echo "Built $FINAL"
