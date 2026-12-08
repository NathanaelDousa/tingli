#!/bin/bash
# Builds the app into build/<APP_NAME>.app. Rename the app by changing APP_NAME.
set -euo pipefail

APP_NAME="Tingli"
BUNDLE_ID="app.tingli"

cd "$(dirname "$0")"
swift build -c release
BIN_DIR=$(swift build -c release --show-bin-path)

APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Tingli" "$APP/Contents/MacOS/$APP_NAME"
sed "s/__APP_NAME__/$APP_NAME/g; s/__BUNDLE_ID__/$BUNDLE_ID/g" Resources/Info.plist > "$APP/Contents/Info.plist"

ICONSET="build/AppIcon.iconset"
if [ ! -f build/AppIcon.icns ] || [ scripts/make_icon.swift -nt build/AppIcon.icns ]; then
  rm -rf "$ICONSET"
  swift scripts/make_icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Dictionary, HSK levels, character breakdowns and stroke order.
if [ ! -f data/app/cedict.tsv ]; then
  echo "error: data/app is missing; see data/LICENSES.md for how to build it" >&2
  exit 1
fi
mkdir -p "$APP/Contents/Resources/Data"
cp data/app/*.tsv data/LICENSES.md "$APP/Contents/Resources/Data/"

# Sign with the local certificate (see scripts/setup_signing.sh) so macOS keeps
# its privacy permissions across rebuilds; fall back to ad-hoc signing.
KEYCHAIN="$PWD/signing/translator-dev.keychain-db"
if [ -f "$KEYCHAIN" ]; then
  security unlock-keychain -p "$(cat signing/keychain-password)" "$KEYCHAIN"
  IDENTITY=$(openssl x509 -in signing/cert.pem -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
  codesign --force --keychain "$KEYCHAIN" --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"
else
  echo "warning: no local signing certificate (run scripts/setup_signing.sh); signing ad-hoc," \
       "so macOS will ask for audio permission again after every rebuild."
  codesign --force --sign - "$APP" >/dev/null
fi
echo "Built $APP"
