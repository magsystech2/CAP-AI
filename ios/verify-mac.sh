#!/bin/bash
# Run from a checkout on macOS 26 with Xcode 26. No signing or install.
set -euo pipefail
cd "$(dirname "$0")"
xcodebuild -version
swift test --package-path KeelCore
derived=$(mktemp -d)
trap 'rm -rf "$derived"' EXIT
for config in Debug Release; do
    xcodebuild -quiet -project Keel.xcodeproj -scheme Keel -configuration "$config" \
        -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath "$derived" \
        CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
    app="$derived/Build/Products/$config-maccatalyst/LineCut.app/Contents"
    plist="$app/Info.plist"
    plutil -lint "$plist"
    for key in NSCameraUsageDescription NSMicrophoneUsageDescription NSPhotoLibraryAddUsageDescription CFBundleShortVersionString; do
        [[ -n "$(plutil -extract "$key" raw -o - "$plist")" ]] || { echo "Missing $key" >&2; exit 1; }
    done
    [[ "$(plutil -extract CFBundleDocumentTypes.0.LSItemContentTypes.0 raw -o - "$plist")" == public.movie ]]
    [[ -x "$app/MacOS/$(plutil -extract CFBundleExecutable raw -o - "$plist")" ]]
    count=0
    for poster in Keel/Samples/template-*.jpg; do
        base=$(basename "$poster" .jpg)
        for ext in jpg mp4; do
            [[ -s "$app/Resources/$base.$ext" ]] || { echo "Missing $base.$ext" >&2; exit 1; }
        done
        count=$((count + 1))
    done
    (( count >= 31 )) || { echo "Missing TrendFrame previews" >&2; exit 1; }
    echo "$config Catalyst bundle passed with $count TrendFrame pairs"
done
