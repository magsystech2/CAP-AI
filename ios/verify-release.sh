#!/bin/bash
# Run on macOS with Xcode 26. This does not sign or upload the app.
set -euo pipefail
cd "$(dirname "$0")"
bash verify-creator.sh

derived=$(mktemp -d)
trap 'rm -rf "$derived"' EXIT
xcodebuild -project Keel.xcodeproj -scheme Keel -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
    CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
app="$derived/Build/Products/Release-iphoneos/Keel.app"
plist="$app/Info.plist"
plutil -lint "$plist"
for key in NSCameraUsageDescription NSMicrophoneUsageDescription NSPhotoLibraryAddUsageDescription CFBundleShortVersionString CFBundleVersion; do
    value=$(plutil -extract "$key" raw -o - "$plist")
    if [[ -z "$value" ]]; then echo "Missing $key" >&2; exit 1; fi
done
count=0
for poster in Keel/Samples/template-*.jpg; do
    base=$(basename "$poster" .jpg)
    for ext in jpg mp4; do
        if [[ ! -s "$app/$base.$ext" ]]; then
            echo "Missing TrendFrame resource $base.$ext" >&2
            exit 1
        fi
    done
    count=$((count + 1))
done
if (( count < 31 )); then echo "Expected at least 31 TrendFrame previews" >&2; exit 1; fi
if [[ ! -d "$app/DDColorTiny.mlmodelc" && ! -d "$app/DDColorTiny.mlpackage" ]]; then
    echo "Colorize model missing" >&2
    exit 1
fi
echo "Verified $count TrendFrame previews, model and usage descriptions."
du -sh "$app"
