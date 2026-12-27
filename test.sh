#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
umask 077
work=$(mktemp -d /tmp/GalleryTests.XXXXXXXX)
trap 'rm -rf "$work"' EXIT

# Build natively, without installing either target or pointing it at a real cache.
# Select the macOS SDK explicitly when Xcode and Command Line Tools differ.
SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
export SDKROOT MACOSX_DEPLOYMENT_TARGET=13.0
swiftc -target "$(uname -m)-apple-macosx13.0" -swift-version 5 Sources/Sources.swift Tests/main.swift -o "$work/sources"
clang -fobjc-arc -O2 -DGALLERY_TESTING -ISources Tests/startup.m \
    -framework Cocoa -framework ImageIO -framework QuartzCore -framework Carbon -framework ScreenSaver \
    -o "$work/startup"

cd "$work"
./sources
./startup
