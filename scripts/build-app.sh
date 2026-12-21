#!/bin/bash
# Construit Photo2plan.app (release) et le signe en ad-hoc pour usage local.
# Usage : scripts/build-app.sh [dossier de sortie]   (défaut : ~/Applications)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$HOME/Applications}"
APP="$OUT_DIR/Photo2plan.app"
VERSION="0.1.0"
BUILD="$(git -C "$ROOT" rev-list --count HEAD)"

echo "→ Build release…"
swift build --package-path "$ROOT" -c release

echo "→ Assemblage de $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/out/Products/Release/Photo2plan" "$APP/Contents/MacOS/Photo2plan"
cp "$ROOT/Resources/Photo2plan.icns" "$APP/Contents/Resources/Photo2plan.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Photo2plan</string>
    <key>CFBundleDisplayName</key>
    <string>Photo2plan</string>
    <key>CFBundleIdentifier</key>
    <string>com.gwendaldannen.Phototoplan</string>
    <key>CFBundleExecutable</key>
    <string>Photo2plan</string>
    <key>CFBundleIconFile</key>
    <string>Photo2plan</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.graphics-design</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "→ Signature ad-hoc"
codesign --force --sign - "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "✓ $APP (version $VERSION, build $BUILD)"
