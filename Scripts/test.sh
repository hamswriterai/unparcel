#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
fixtures="$(mktemp -d "$PWD/build/test.XXXXXX")"
trap 'rm -rf "$fixtures"' EXIT
/usr/bin/python3 Tests/fixtures.py "$fixtures"
for cpu in arm64 x86_64; do
    xcrun swiftc -O -swift-version 5 -target "$cpu-apple-macos13.0" -import-objc-header Sources/Archive.h \
        Sources/{Formats,Extraction,Volumes,RARVolumes,ArchiveInput,SevenZip,SevenZipAES,SevenZipChecks}.swift Tests/Runner.swift -larchive -o "build/test-$cpu"
    if [[ "$cpu" == "$(uname -m)" ]] || { [[ "$cpu" == x86_64 ]] && /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; }; then
        echo "Running $cpu tests"
        /usr/bin/arch "-$cpu" "build/test-$cpu" "$fixtures"
    else
        echo "Compiled $cpu tests. Execution unavailable on this Mac."
    fi
done
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" -import-objc-header Sources/Archive.h \
    Sources/{Formats,Extraction,Volumes,RARVolumes,ArchiveInput,SevenZip,SevenZipAES,SevenZipChecks,FolderAccess,AppModel}.swift Tests/Queue.swift -larchive -o build/test-queue
build/test-queue "$fixtures"
