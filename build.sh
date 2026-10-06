#!/bin/zsh
# Dyno’yu derler ve dist/ klasörüne kopyalar.
# Kullanım: ./build.sh  (dist/Dyno.app üretir)
set -e
cd "$(dirname "$0")"

xcodebuild \
    -project DynoIsland.xcodeproj \
    -scheme DynoIsland \
    -configuration Release \
    -derivedDataPath build/DerivedData \
    -destination 'platform=macOS' \
    build

mkdir -p dist
rm -rf dist/Dyno.app
cp -R build/DerivedData/Build/Products/Release/Dyno.app dist/
rm -rf dist/DynoIsland.app

echo "✓ dist/Dyno.app hazır"
