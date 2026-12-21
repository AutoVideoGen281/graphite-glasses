#!/bin/sh
# Gets speech for both apps. Run it once before building. The phone hears and speaks itself, so it works the same on
# every phone and while it is locked.
#
# Speech to text: whisper.cpp (MIT) and its English "base" model.
#   https://github.com/ggml-org/whisper.cpp/releases/tag/v1.9.6
#   https://huggingface.co/ggerganov/whisper.cpp (ggml-base.en-q5_1.bin, 60 MB)
# Text to speech: Piper voices run by sherpa-onnx 1.13.8 (Apache 2.0), with ONNX Runtime (MIT).
#   https://github.com/k2-fsa/sherpa-onnx/releases/tag/v1.13.8
#   Female: Piper "amy" (medium). Male: Piper "ryan" (medium), whose recordings are CC BY-NC-SA 4.0: not for a product
#   that is sold. Both voices read words through espeak-ng, which is GPL 3. See docs/speech.md before shipping.
#
# Every download is checked against a fixed checksum. Everything goes in folders git ignores:
#   app/modules/graphite/vendor/      sources, and Android's parts (Gradle packs them in)
#   app/modules/graphite/ios/Vendor/  the iPhone's parts
# Android compiles whisper.cpp itself (src/main/cpp/CMakeLists.txt). This builds whisper.cpp for iPhone,
# which needs Xcode and CMake.
#
# Usage: scripts/get-speech.sh
set -eu
cd "$(dirname "$0")/.."

vendor=app/modules/graphite/vendor
ios=app/modules/graphite/ios/Vendor
src=$vendor/src
mkdir -p "$src" "$vendor/assets/whisper" "$ios/models"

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

# --- Speech to text ---------------------------------------------------------------------------------------------
whisper=1.9.6
model=ggml-base.en-q5_1.bin
get "$src/whisper.cpp-$whisper.tar.gz" "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v$whisper.tar.gz" \
  7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
[ -d "$src/whisper.cpp-$whisper" ] || tar -xzf "$src/whisper.cpp-$whisper.tar.gz" -C "$src"
get "$vendor/assets/whisper/$model" "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$model" \
  4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f
cp "$vendor/assets/whisper/$model" "$ios/models/$model"

framework="$ios/whisper.xcframework"
if [ -f "$framework/.version" ] && [ "$(cat "$framework/.version")" = "$whisper" ]; then
  echo "whisper.cpp $whisper for iPhone is already there"
else
  command -v cmake >/dev/null || { echo "Install CMake first (brew install cmake)" >&2; exit 1; }
  w="$src/whisper.cpp-$whisper"
  build="$w/build-ios"
  echo "Building whisper.cpp for iPhone (a few minutes)"
  # Processor only: iOS doesn't let apps use the graphics chip in the background.
  cmake -S "$w" -B "$build" -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF \
    -DWHISPER_BUILD_SERVER=OFF -DWHISPER_ALL_WARNINGS=OFF -DGGML_METAL=OFF -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF -DGGML_BLAS=OFF >/dev/null
  cmake --build "$build" --config Release -- -quiet
  pkg="$build/pkg"
  rm -rf "$pkg" && mkdir -p "$pkg/include"
  r=Release-iphoneos
  libtool -static -o "$pkg/libwhisper.a" "$build/src/$r/libwhisper.a" "$build/ggml/src/$r/libggml-base.a" \
    "$build/ggml/src/$r/libggml-cpu.a" "$build/ggml/src/$r/libggml.a" 2>/dev/null
  cp "$w/include/whisper.h" "$w/ggml/include/ggml.h" "$w/ggml/include/ggml-cpu.h" "$w/ggml/include/ggml-backend.h" \
    "$w/ggml/include/ggml-alloc.h" "$pkg/include/"
  printf 'module whisper {\n  header "whisper.h"\n  link "c++"\n  export *\n}\n' > "$pkg/include/module.modulemap"
  rm -rf "$framework"
  xcodebuild -create-xcframework -library "$pkg/libwhisper.a" -headers "$pkg/include" -output "$framework" >/dev/null
  echo "$whisper" > "$framework/.version"
fi

# --- Text to speech ---------------------------------------------------------------------------------------------
sherpa=1.13.8
releases=https://github.com/k2-fsa/sherpa-onnx/releases/download
get "$src/sherpa-onnx-$sherpa.tar.gz" "https://github.com/k2-fsa/sherpa-onnx/archive/refs/tags/v$sherpa.tar.gz" \
  b0374cc56dbc186d442ae73d5de743bb092470b640c4c50ce7b029044c0c4fa8
[ -d "$src/sherpa-onnx-$sherpa" ] || tar -xzf "$src/sherpa-onnx-$sherpa.tar.gz" -C "$src"

# Android: sherpa-onnx's own build, and its Kotlin file, which the library expects unchanged.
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
cp "$src/sherpa-onnx-$sherpa/sherpa-onnx/kotlin-api/Tts.kt" "$vendor/kotlin/com/k2fsa/sherpa/onnx/Tts.kt"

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

# The two voices. Both apps call them female and male, so the voices can change without changing the apps.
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

echo "Speech is ready: whisper.cpp $whisper, sherpa-onnx $sherpa, and the female and male voices"
