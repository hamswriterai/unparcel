#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/Unparcel.app
contents="$app/Contents"
mkdir -p build/App.iconset "$contents/MacOS" "$contents/Resources"
xcrun swiftc Sources/Formats.swift Scripts/Manifest.swift -o build/manifest
build/manifest "$contents/Info.plist"
plutil -lint "$contents/Info.plist" Resources/Unparcel.entitlements
xcrun swift Scripts/Artwork.swift
iconutil -c icns build/App.iconset -o "$contents/Resources/AppIcon.icns"
cp build/Parcel.png LICENSE "$contents/Resources/"
for cpu in arm64 x86_64; do
    echo "Building $cpu"
    xcrun swiftc -O -whole-module-optimization -swift-version 5 -target "$cpu-apple-macos13.0" \
        -import-objc-header Sources/Archive.h Sources/*.swift -larchive -o "build/Unparcel-$cpu"
done
xcrun lipo -create build/Unparcel-arm64 build/Unparcel-x86_64 -output "$contents/MacOS/Unparcel"
codesign --force --sign - --timestamp=none --options runtime --entitlements Resources/Unparcel.entitlements "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"
xcrun lipo -archs "$contents/MacOS/Unparcel"
echo "Built $app"
