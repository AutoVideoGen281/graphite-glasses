#!/bin/sh
# Gets what speech needs inside both apps. Run it once before building. The phone hears and speaks itself, so it works
# while it is locked.
#
# sherpa-onnx 1.13.8 (Apache 2.0), with ONNX Runtime (MIT), runs the speech models, except
# listening and the "Smooth" voice on the iPhone, which use Apple's Core ML:
#   https://github.com/k2-fsa/sherpa-onnx/releases/tag/v1.13.8
# The "Quick" voices are Piper's, and are inside the app:
#   Female: Piper "amy" (medium). Male: Piper "ryan" (medium), whose recordings are CC BY-NC-SA 4.0: not for a product
#   that is sold. They read words through espeak-ng, which is GPL 3. See docs/speech.md before shipping.
# What hears the wearer, and the two better voices, are downloaded by the app itself, not by this script.
# They are listed in app/modules/graphite/ios/Assets/speech/models.json, and iphone.json for the iPhone's own.
#
# Every download is checked against a fixed checksum. Everything goes in folders git ignores:
#   app/modules/graphite/vendor/      sources, and Android's parts (Gradle packs them in)
#   app/modules/graphite/ios/Vendor/  the iPhone's parts
#
# Usage: scripts/get-speech.sh
set -eu
cd "$(dirname "$0")/.."

vendor=app/modules/graphite/vendor
ios=app/modules/graphite/ios/Vendor
src=$vendor/src
mkdir -p "$src" "$ios"

check() {
  if [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" != "$2" ]; then
    echo "$1 doesn't match its checksum. Delete it and run this again." >&2
    exit 1
  fi
}
# get <file> <url> <checksum>
get() {
  if [ ! -f "$1" ]; then
    echo "Downloading $(basename "$1")"
    curl -fL --progress-bar -o "$1.part" "$2"
    mv "$1.part" "$1"
  fi
  check "$1" "$3"
}

# --- The library -------------------------------------------------------------------------------------------------
sherpa=1.13.8
releases=https://github.com/k2-fsa/sherpa-onnx/releases/download
get "$src/sherpa-onnx-$sherpa.tar.gz" "https://github.com/k2-fsa/sherpa-onnx/archive/refs/tags/v$sherpa.tar.gz" \
  b0374cc56dbc186d442ae73d5de743bb092470b640c4c50ce7b029044c0c4fa8
[ -d "$src/sherpa-onnx-$sherpa" ] || tar -xzf "$src/sherpa-onnx-$sherpa.tar.gz" -C "$src"

# Android: sherpa-onnx's own build, and its Kotlin files, which the library expects unchanged.
get "$src/sherpa-onnx-v$sherpa-android.tar.bz2" "$releases/v$sherpa/sherpa-onnx-v$sherpa-android.tar.bz2" \
  2ff63469a71cb6009aa2e3ed5f4a670f8abdcbe4bb9ffd23776afc792a6b4f44
if [ ! -f "$vendor/jniLibs/arm64-v8a/libsherpa-onnx-jni.so" ]; then
  work=$(mktemp -d)
  tar -xjf "$src/sherpa-onnx-v$sherpa-android.tar.bz2" -C "$work"
  mkdir -p "$vendor/jniLibs/arm64-v8a"
  cp "$work/jniLibs/arm64-v8a/libsherpa-onnx-jni.so" "$work/jniLibs/arm64-v8a/libonnxruntime.so" "$vendor/jniLibs/arm64-v8a/"
  rm -rf "$work"
fi
mkdir -p "$vendor/kotlin/com/k2fsa/sherpa/onnx"
for f in Tts OfflineRecognizer OfflineStream FeatureConfig HomophoneReplacerConfig QnnConfig; do
  cp "$src/sherpa-onnx-$sherpa/sherpa-onnx/kotlin-api/$f.kt" "$vendor/kotlin/com/k2fsa/sherpa/onnx/"
done

# iPhone: the frameworks sherpa-onnx's Swift package uses, with the same checksums, and its Swift file.
get "$src/sherpa-onnx-v$sherpa-ios-static.xcframework.zip" "$releases/xcframework/sherpa-onnx-v$sherpa-ios-static.xcframework.zip" \
  6b8e769cb153343270fdccbe92e3b3db0d1c421d67fa0989ab01fdf5b2fcf2de
get "$src/onnxruntime-ios-static-1.28.2.xcframework.zip" \
  "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip" \
  2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599
# CocoaPods links a framework by its folder's name, so the folder is named after the library inside: SherpaOnnxC.
if [ ! -d "$ios/SherpaOnnxC.xcframework" ] || [ ! -d "$ios/onnxruntime.xcframework" ]; then
  rm -rf "$ios/SherpaOnnxC.xcframework" "$ios/sherpa-onnx.xcframework" "$ios/onnxruntime.xcframework"
  unzip -q "$src/sherpa-onnx-v$sherpa-ios-static.xcframework.zip" -d "$ios"
  mv "$ios/sherpa-onnx.xcframework" "$ios/SherpaOnnxC.xcframework"
  unzip -q "$src/onnxruntime-ios-static-1.28.2.xcframework.zip" -d "$ios"
fi
mkdir -p "$ios/sherpa"
# It imports the C library only inside a Swift package. CocoaPods isn't one, so the import is made unconditional.
sed 's/^#if SWIFT_PACKAGE$/#if true/' "$src/sherpa-onnx-$sherpa/swift-api-examples/SherpaOnnx.swift" > "$ios/sherpa/SherpaOnnx.swift"

# The two Quick voices. Both apps call them female and male, so the voices can change without changing the apps.
voice() { # voice <female|male> <piper name> <model checksum>
  tar="$src/vits-piper-$2.tar.bz2"
  if [ ! -f "$src/vits-piper-$2/$2.onnx" ]; then
    echo "Downloading the $1 voice (about 60 MB)"
    curl -fL --progress-bar -o "$tar" "$releases/tts-models/vits-piper-$2.tar.bz2"
    tar -xjf "$tar" -C "$src"
    rm -f "$tar"
  fi
  check "$src/vits-piper-$2/$2.onnx" "$3"
  check "$src/vits-piper-$2/tokens.txt" 87c8ef66eae5473ed0cc0366b3964c736ca6c5f676c979522ea31234e47430b9
  for out in "$vendor/assets/piper/$1" "$ios/piper/$1"; do
    mkdir -p "$out"
    cp "$src/vits-piper-$2/$2.onnx" "$out/model.onnx"
    cp "$src/vits-piper-$2/tokens.txt" "$out/tokens.txt"
  done
  # How Piper says words, shared by both voices. English only: the other languages' word lists are left out.
  for out in "$vendor/assets/piper" "$ios/piper"; do
    if [ ! -d "$out/espeak-ng-data" ]; then
      cp -R "$src/vits-piper-$2/espeak-ng-data" "$out/espeak-ng-data"
      find "$out/espeak-ng-data" -maxdepth 1 -name '*_dict' ! -name 'en_dict' -delete
    fi
  done
}
voice female en_US-amy-medium fbaa8e36d8f26fe6f3ebb65cab461e629d8b37a5b7c5fb78fb64317db73e1c25
voice male en_US-ryan-medium 7194c57359c49aaa1abb9c66d6d30d376475859f4ffdfd9c0415be8e032565f9

echo "Speech is ready: sherpa-onnx $sherpa, and the female and male voices"
