#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
DERIVED="$ROOT/.build/ReleasePackage"

echo "→ Building Release Dyno…"
xcodebuild \
  -project "$ROOT/DynoIsland.xcodeproj" \
  -scheme DynoIsland \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  -destination 'platform=macOS' \
  build

APP_SRC="$DERIVED/Build/Products/Release/Dyno.app"
mkdir -p "$DIST"
rm -rf "$DIST/Dyno.app"
cp -R "$APP_SRC" "$DIST/Dyno.app"

# Tam AppIcon.icns’i zorla yerleştir (TCC / Sistem Ayarları için).
if [[ -f "$ROOT/DynoIsland/Resources/AppIcon.icns" ]]; then
  cp -f "$ROOT/DynoIsland/Resources/AppIcon.icns" "$DIST/Dyno.app/Contents/Resources/AppIcon.icns"
fi

# Xcode'un ürettiği ikonu değiştirmek kaynak mührünü bozar; aynı kimlikle yeniden imzala.
taskSigningIdentity="$(/usr/bin/codesign -dv --verbose=2 "$APP_SRC" 2>&1 | /usr/bin/awk '/^Authority=/ && !identity { sub(/^Authority=/, ""); identity=$0 } END { print identity }')"
if [[ -z "$taskSigningIdentity" ]]; then
  taskSigningIdentity="-"
fi
/usr/bin/codesign --force --sign "$taskSigningIdentity" --timestamp=none \
  --preserve-metadata=identifier,entitlements,flags "$DIST/Dyno.app"
/usr/bin/codesign --verify --deep --strict "$DIST/Dyno.app"
rm -rf "$DIST/DynoIsland.app"

# Masaüstüne de kopyala (varsa)
if [[ -d "$HOME/Desktop" ]]; then
  rm -rf "$HOME/Desktop/Dyno.app"
  cp -R "$DIST/Dyno.app" "$HOME/Desktop/Dyno.app"
  rm -rf "$HOME/Desktop/DynoIsland.app"
  echo "→ Copied to ~/Desktop/Dyno.app"
fi

echo "→ Packaged: $DIST/Dyno.app"
# İkon önbelleğini tazele
 /usr/bin/touch "$DIST/Dyno.app" || true
open "$DIST"
