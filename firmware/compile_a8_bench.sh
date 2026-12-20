#!/bin/sh
set -eu
cd "$(dirname "$0")"
# Use the same ESP32 Arduino core and profile as the A7 baseline.
# Compiles only; does not flash the board.
arduino-cli compile --fqbn esp32:esp32:esp32s3:FlashSize=8M,PSRAM=opi,PartitionScheme=default_8MB \
  --build-property 'compiler.cpp.extra_flags=-DGRAPHITE_BENCH_AUTOPLAY=1' GraphiteA7
