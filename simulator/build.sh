#!/bin/sh
# Builds "Pretend glasses.app" into simulator/build.
set -eu
cd "$(dirname "$0")"
app="build/Pretend glasses.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
xcrun swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  Sources/*.swift ../lukas-kit/Sources/Graphite.swift ../lukas-kit/Sources/Link.swift \
  -o "$app/Contents/MacOS/PretendGlasses"
codesign --force --sign - "$app"
echo "Built simulator/$app"

# The two speech modes need the models in app/modules/graphite/vendor/lab. Without them the glasses still work.
if [ -d ../app/modules/graphite/vendor/lab ] && command -v cmake >/dev/null; then
  cmake -S Speech -B build/speech -DCMAKE_BUILD_TYPE=Release >/dev/null 2>&1
  cmake --build build/speech --target speech-engine -j4 >/dev/null
  echo "Built simulator/build/speech/speech-engine"
fi
