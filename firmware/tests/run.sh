#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
fw=firmware
native=app/modules/graphite
ios=$native/ios
pcm=lukas-kit/Sources/ptt_test_reply_16k.pcm
android_pcm=$native/android/src/main/res/raw/ptt_test_reply_16k.pcm
cmp "$pcm" "$android_pcm"
cxx(){ c++ -O2 -std=c++17 -I"$fw" -I"$fw/virtual" "$@"; }
cxx "$fw/autoplay.cpp" -o "$out/auto"
"$out/auto"
cxx "$fw/tests/board.cpp" -o "$out/board"
cxx -DGRAPHITE_OPEN_REPLY=0 "$fw/tests/board.cpp" -o "$out/board-1.2.1"
swift_build(){ swiftc -swift-version 5 -module-cache-path "${GRAPHITE_CACHE:-$out/cache}" "$ios/LukasKit/Graphite.swift" "$ios/LukasKit/Link.swift" "$ios/Link/PhoneLink.swift" "$@"; }
swift_build "$fw/tests/main.swift" -o "$out/swift"
python3 "$fw/tests/exchange.py" "$out/board-1.2.1" "$out/swift" "$pcm"
python3 "$fw/tests/exchange.py" --open "$out/board" "$out/swift" "$pcm"
swift_build simulator/Sources/GlassesEngine.swift simulator/Tests/main.swift -o "$out/simulator"
"$out/simulator" "$pcm"
cxx lukas-kit/Tests/a8_wire_smoke.cpp -o "$out/wire"
"$out/wire" protocol/test-frames.bin
if [[ ${1:-} == --android ]]; then
  kotlinc "$native"/android/src/main/link/com/graphiteglasses/app/link/*.kt "$fw/tests/AndroidPeer.kt" -include-runtime -d "$out/android.jar"
  python3 "$fw/tests/exchange.py" "$out/board-1.2.1" java -jar "$out/android.jar" "$android_pcm"
  python3 "$fw/tests/exchange.py" --open "$out/board" java -jar "$out/android.jar" "$android_pcm"
else
  echo 'Android skipped. Include --android with kotlinc and Java 17+ on PATH.'
fi
(cd firmware/bench && python3 -B -m unittest)
