#!/bin/bash
# Compile on the destination Mac so the bundles match its architecture.
set -euo pipefail
cd "$(dirname "$0")"
# Select the macOS SDK explicitly when Xcode and Command Line Tools differ.
SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
export SDKROOT MACOSX_DEPLOYMENT_TARGET=13.0
arch=$(uname -m)
if [[ $(sysctl -n hw.optional.arm64 2>/dev/null || true) == 1 ]]; then arch=arm64; fi
target="$arch-apple-macosx13.0"
mkdir -p build
out=$(mktemp -d "$PWD/build/.compile.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
app="$out/Gallery Settings.app"
saver="$out/Gallery.saver"
mkdir -p "$app/Contents/"{MacOS,Resources} "$saver/Contents/MacOS"
cp Sources/Settings.plist "$app/Contents/Info.plist"
cp Sources/Saver.plist "$saver/Contents/Info.plist"
src="$PWD/Sources"
(cd "$out"; xcrun swift "$src/Art.swift"; iconutil -c icns Gallery.iconset -o "$app/Contents/Resources/Gallery.icns")
xcrun clang -target "$target" -O2 -Wall -fobjc-arc -bundle Sources/Gallery.m \
    -framework Carbon -framework ScreenSaver -framework Cocoa -framework QuartzCore -framework ImageIO \
    -o "$saver/Contents/MacOS/Gallery"
xcrun clang -target "$target" -O2 -Wall -fobjc-arc -c Sources/Bridge.m -o "$out/Bridge.o"
xcrun swiftc -swift-version 5 -target "$target" -import-objc-header Sources/Bridge.h \
    Sources/{Sources,Picker,Store,Editor,main}.swift "$out/Bridge.o" -o "$app/Contents/MacOS/GallerySettings"
for bundle in "$app" "$saver"; do
    codesign --force --sign - "$bundle"
    codesign --verify --strict "$bundle"
    rm -rf "build/$(basename "$bundle")"
    mv "$bundle" build/
done
echo "Built Gallery for $arch in build/"
