#!/bin/bash
# From the checkout, run bash ios/verify-creator.sh on a Mac with Xcode 26.
set -euo pipefail
cd "$(dirname "$0")"
xcodebuild -version
swift test --package-path KeelCore
for destination in 'generic/platform=iOS Simulator' 'generic/platform=iOS'; do
    configuration=Debug
    if [[ "$destination" == 'generic/platform=iOS' ]]; then configuration=Release; fi
    xcodebuild -project Keel.xcodeproj -scheme Keel -configuration "$configuration" \
        -destination "$destination" CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete build
done
