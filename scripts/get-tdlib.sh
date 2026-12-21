#!/bin/sh
# Gets TDLib, Telegram's official library, for the iPhone app. Run it once before building for iPhone.
#
# Telegram only publishes TDLib as source code. This takes Swiftgram's TDLibFramework, which compiles Telegram's
# official code (unchanged, only the build scripts are patched) on GitHub's public servers:
# https://github.com/Swiftgram/TDLibFramework/releases/tag/1.8.71-96f502d3
# The download is checked against the checksum they publish, and only the iPhone and simulator parts are kept.
# It goes in a folder git ignores: about 400 MB, too big for the repo.
#
# Android needs nothing from here: Gradle gets TDLib from Maven Central (dev.g000sha256:tdl-coroutines-android).
#
# Usage: scripts/get-tdlib.sh [path to an already downloaded TDLibFramework.zip]
set -eu
cd "$(dirname "$0")/.."

version=1.8.71-96f502d3
sum=f5e7e8f6345ede186ceaf7881cc4f06955d3344e819e76f4179a142d2a7eb131
out=app/modules/graphite/ios/Vendor/TDLibFramework.xcframework

if [ -f "$out/.version" ] && [ "$(cat "$out/.version")" = "$version" ]; then
  echo "TDLib $version is already there"
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
zip=${1:-}
if [ -z "$zip" ]; then
  zip="$work/TDLibFramework.zip"
  echo "Downloading TDLib $version (360 MB)"
  curl -fL --progress-bar -o "$zip" "https://github.com/Swiftgram/TDLibFramework/releases/download/$version/TDLibFramework.zip"
fi

if [ "$(shasum -a 256 "$zip" | cut -d' ' -f1)" != "$sum" ]; then
  echo "The download doesn't match the published checksum. Nothing was changed." >&2
  exit 1
fi

unzip -q "$zip" 'TDLibFramework.xcframework/Info.plist' 'TDLibFramework.xcframework/ios-arm64/*' \
  'TDLibFramework.xcframework/ios-arm64_x86_64-simulator/*' -d "$work"
# Keep only the two parts in the framework's list, so Xcode doesn't look for the others.
python3 - "$work/TDLibFramework.xcframework/Info.plist" <<'EOF'
import plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f: p = plistlib.load(f)
p["AvailableLibraries"] = [l for l in p["AvailableLibraries"] if l["LibraryIdentifier"] in ("ios-arm64", "ios-arm64_x86_64-simulator")]
assert len(p["AvailableLibraries"]) == 2
with open(path, "wb") as f: plistlib.dump(p, f)
EOF
echo "$version" > "$work/TDLibFramework.xcframework/.version"
rm -rf "$out"
mkdir -p "$(dirname "$out")"
mv "$work/TDLibFramework.xcframework" "$out"
echo "TDLib $version is ready in $out"
