# Graphite A8 • voice bench

The A8 bench uses Michel's native Swift and Kotlin phone links with the unchanged revision 1.2.1 kit. Hold to talk and release once. The expected response is the bundled 1.66-second recording “Graphite is ready”. A fresh press during the response cancels. Camera commands are disabled in this build. Keep the camera disconnected.

## Target and proposed wiring

There is no physical board yet. The current target is a **custom ESP32-S3-PICO-1-N8R8** profile with 8 MB quad flash and 8 MB octal PSRAM. ESP32-S31 is a possible future design. A generic S3 development board, XIAO Sense and this custom pinout are not interchangeable.

| Function | Controller GPIO | Direction at controller |
|---|---|---|
| Push-to-talk switch to ground | 4 | Active-low input with pull-up |
| PDM microphone clock and data | 7 and 9 | Clock out, data in |
| I²S amplifier BCLK, WS and DIN | 5, 6 and 8 | Outputs to digital amplifier |
| Status LED | 21 | Active low |
| Camera standby and reset | 41 and 42 | Parked high and low respectively |

The audio output is mono duplicated onto two I²S slots. A speaker requires an amplifier. See [Pins.h](GraphiteA7/Pins.h) for the other reservations. This is a signal assignment, not an electrically validated schematic. Confirm the exact borrowed board, microphone, amplifier, supply, GPIO availability and logic levels before wiring. Use synthetic or public audio only on this unauthenticated bench link.

## Build and test

From the repository root, using Arduino CLI with Espressif Arduino core 3.2.1, run the following compile-only command.

    sh firmware/compile_a8_bench.sh

The source folder remains GraphiteA7 for compatibility with the kit's C++ smoke test. The build script sets GRAPHITE_BENCH_AUTOPLAY=1 to select A8. Opening the sketch directly without that flag selects the older manual playback mode. The bench advertises Graphite A8 Bench. It requires a 97-byte characteristic value, corresponding to ATT MTU 100 or greater. It accepts writes with and without response. The [protocol](../protocol/BLUETOOTH.md) describes the live microphone stream, early playback and types 15 and 19.

For the host regression suite, use Swift, a C++17 compiler and Python 3. For both platforms add Kotlin/JVM and Java 17 or newer to PATH.

    bash firmware/tests/run.sh --android

Omit --android for Swift only. The host driver replaces Arduino peripherals, Bluetooth callbacks and time. It runs the sketch and each app's PhoneLink in separate processes and compares the exact reply bytes with [the reference](../protocol/test-frames.bin). The harness supplies acknowledgement events. It does not test real CoreBluetooth or Android GATT scheduling, notifications while locked, OS permissions, or the speakers.

## Open reply • 21 December 2026

The board can now start speaking before the phone knows how long the answer is, so the answer plays while ChatGPT is still writing it. The rules are in [the protocol](../protocol/BLUETOOTH.md#open-reply):

- READY says the board can take an open reply.
- The phone sends pieces with `n` = 0, then type 20 with the total.
- Playback starts with 65 pieces in a row that arrived at least as fast as they play. Otherwise it waits for the total.
- When playback runs dry, it waits for 40 pieces (0.4 s) before going on.

Build with `-DGRAPHITE_OPEN_REPLY=0` for a board that behaves exactly like revision 1.2.1. The host suite runs both boards against both phone links. The smoke test adds four open-reply checks. Not yet measured on hardware. Details are in [the voice report](../docs/voice-report.md).

If `kotlinc` isn't installed, the Android half of the suite can use the Kotlin compiler Gradle already downloaded, or `brew install kotlin`.

## Phase 1 verification • 20 December 2026

- Both phone implementations matched all 166 reference packets and requested acknowledgement for every twentieth sequential packet and the last packet. The tests check each received microphone block's starting sample and require the decoded test reply to exceed 15 dB signal-to-noise against the fixture.
- Each platform completed 30 consecutive host exchanges. The suite also exercised microphone and reply loss, cancellation, a missing final notification, a pending write, disconnect during playback, stale packets, microphone failure and the eight-second cap.
- The original short recording left the phone on turn 21 when turn 22 started. The firmware now emits a cancel on local abandonment. Both phone links allow a newer valid start to supersede an incomplete turn while preserving the pending acknowledgement slot.
- The 8 MB ESP32-S3 image compiled and passed esptool checksum and validation hash checks. No device was flashed. No physical timing or live ChatGPT voice result is claimed.

## Physical acceptance still open

With a verified matching board, measure foreground playback first, interrupt playback, then reconnect and verify silence until the next press. Repeat with each phone locked. Record at least 30 locked attempts per phone on one monotonic clock from button release to the first audible syllable. Count misses and duplicates. Require every trial to succeed and p95 strictly below four seconds. A transfer-complete timestamp cannot substitute for acoustic onset.

Use a copy of [the blank timing sheet](bench/bench_results_template.csv) for each device. Run the scorer separately per phone. For timeout recovery, use the independent app, board and observer events defined in [the reconnect checker](bench/check_reconnect.py). A phone callback alone cannot establish a physical disconnect. Missing board or acoustic observations remain inconclusive.

    python3 firmware/bench/score_voice_gate.py path/to/measurements.csv
    python3 firmware/bench/check_reconnect.py path/to/reconnect.csv
