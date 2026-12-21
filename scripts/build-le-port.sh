#!/bin/bash
# Construit Le Port.app sans les modules de capture ou de photogrammétrie.
# Usage : scripts/build-le-port.sh [dossier de sortie]   (défaut : dist)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$ROOT/dist}"
APP="$OUT_DIR/Le Port.app"
VERSION="0.1.0"
BUILD="$(git -C "$ROOT" rev-list --count HEAD)"

echo "→ Build autonome : Le Port + BoatLibraryUI + BoatLibrary…"
swift build --package-path "$ROOT" -c release --product LePort

echo "→ Assemblage de $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/out/Products/Release/LePort" "$APP/Contents/MacOS/LePort"

ICON="$ROOT/Resources/LePort.icns"
if [[ ! -f "$ICON" ]]; then
    echo "Icône absente : $ICON" >&2
    echo "Lancer : swift Resources/make-base-de-bateaux-logo.swift" >&2
    exit 1
fi
cp "$ICON" "$APP/Contents/Resources/LePort.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Le Port</string>
    <key>CFBundleDisplayName</key>
    <string>Le Port</string>
    <key>CFBundleIdentifier</key>
    <string>com.gwendaldannen.BaseDeBateaux</string>
    <key>CFBundleExecutable</key>
    <string>LePort</string>
    <key>CFBundleIconFile</key>
    <string>LePort</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.business</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "→ Signature ad-hoc"
codesign --force --sign - "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "✓ $APP (version $VERSION, build $BUILD) — sans photogrammétrie"
