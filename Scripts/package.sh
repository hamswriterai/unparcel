#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw dist/Unparcel.app/Contents/Info.plist)"
name="Unparcel-$version"
scratch="$(mktemp -d "$PWD/build/package.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/$name"
# Package the working copies of tracked files to exclude local test archives
# and signing keys stored alongside the source.
if [[ -e .git ]]; then
    git ls-files -z | COPYFILE_DISABLE=1 tar -cf - --no-recursion --null -T - | tar -xf - -C "$scratch/$name"
else
    # A downloaded source ZIP can also be built and packaged without Git.
    cp .gitattributes .gitignore LICENSE Makefile README.md CONTRIBUTING.md SECURITY.md "$scratch/$name/"
    mkdir -p "$scratch/$name"/{Docs,Resources,Scripts,Sources,Tests}
    cp Docs/Unparcel.png "$scratch/$name/Docs/"
    cp Resources/Unparcel.entitlements "$scratch/$name/Resources/"
    cp Scripts/*.sh Scripts/*.swift "$scratch/$name/Scripts/"
    cp Sources/*.h Sources/*.swift "$scratch/$name/Sources/"
    cp Tests/*.py Tests/*.swift "$scratch/$name/Tests/"
fi
ditto -c -k --keepParent --norsrc --noextattr --noacl "$scratch/$name" "dist/$name-source.zip"
ditto -c -k --keepParent --norsrc --noextattr --noacl dist/Unparcel.app "dist/$name-macOS.zip"
ditto -x -k "dist/$name-macOS.zip" "$scratch/check"
codesign --verify --strict --all-architectures "$scratch/check/Unparcel.app"
for cpu in arm64 x86_64; do
    xcrun lipo "$scratch/check/Unparcel.app/Contents/MacOS/Unparcel" -verify_arch "$cpu"
done
(cd dist && shasum -a 256 "$name-macOS.zip" "$name-source.zip" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
