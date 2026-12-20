#!/bin/sh
# Runs every test that doesn't need a phone.
set -eu
cd "$(dirname "$0")/.."

echo "Lukas's checks"
sh lukas-kit/run_checks.sh | tail -1

echo "Pretend glasses and the iPhone app's phone code"
simulator/build.sh
xcrun swiftc -swift-version 5 simulator/Sources/GlassesEngine.swift lukas-kit/Sources/Graphite.swift \
  lukas-kit/Sources/Link.swift ios/Graphite/PhoneLink.swift simulator/Tests/main.swift -o simulator/build/checks
simulator/build/checks lukas-kit/Sources/ptt_test_reply_16k.pcm

echo "iPhone app"
xcodebuild -quiet -project ios/Graphite.xcodeproj -scheme Graphite -destination 'generic/platform=iOS' \
  -derivedDataPath ios/build CODE_SIGNING_ALLOWED=NO build
echo "Builds for iPhone"

echo "Android app"
(cd android && ./gradlew --console=plain -q assembleDebug testDebugUnitTest)
echo "Builds, and all tests pass"
