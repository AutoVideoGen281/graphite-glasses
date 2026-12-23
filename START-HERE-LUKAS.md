# Start here, Lukas

We are building AI glasses that work with a phone. The glasses listen and speak, and the phone does the AI work. Michel makes the phone apps. You make the code for the board.

## Read these first

1. The AI glasses blueprint: the whole product in five pages. It isn't public, so Michel sends you the PDF. It is the plan, so where it differs from the code or your board, tell us and we'll update it. Please don't add it to this project.
2. [How the phone and the glasses talk](protocol/BLUETOOTH.md): every Bluetooth message, the rules when something goes wrong, and the speeds we measured. The board has to follow this page.
3. [README](README.md): what is in each folder and how to run it.

## Where we are

- The iPhone and Android apps connect over real Bluetooth and play a recorded reply, also with the phone locked.
- We tested them with "pretend glasses", a Mac program that acts as the glasses. No real board has been tested.
- The main app answers out loud: the glasses' voice becomes text on the phone, then goes to ChatGPT, and the answer is spoken in the voice chosen in Settings. The phone downloads what it needs to hear (661 MB) by itself on Wi-Fi. The answer plays while ChatGPT is still writing it, with the new [open reply](protocol/BLUETOOTH.md#open-reply). The small test apps still use the recording. There is no camera or wake word yet.
- What changed in your sketch for the open reply, and what to check on the board, is in [the voice report](docs/voice-report.md#for-lukas-the-firmware-change).
- A question can now be 5 minutes and an answer 60 seconds. That changed `Wire.h`, some timeouts and how lost voice is repaired in your sketch: see [the firmware notes](firmware/README.md#longer-turns--23-december-2026).

We kept your phone kit, revision 1.2.1, unchanged in `lukas-kit`. The iPhone app and the Mac program use its message and sound code. The Bluetooth connection is our own, and the Android app is a new version in Kotlin that produces exactly the same bytes as your kit.

## Firmware answers for Michel

- The [A8 firmware and proposed wiring](firmware/README.md) target ESP32-S3-PICO-1-N8R8. We have no physical board yet. The ESP32-S31 idea remains separate.
- The microphone sends one audio block at a time while held. The reply characteristic supports both normal and unacknowledged writes.
- Type 19 requests intermediate gaps during download. Type 15 requests remaining pieces after a lull, including a missing last piece. Both use the same bit mask.
- Release queues playback. With enough contiguous audio the board starts before the whole answer arrives. It never starts while the original press is held.
- The [host tests](firmware/tests/run.sh) run the sketch against both native phone links. The kit remains unchanged. A newer valid recording can recover from a dropped end or cancel notification.

## The first test with a real board

1. Put your code on the board and turn it on.
2. Open Graphite on a phone and pick the board.
3. Hold the button, say something, and let go. The glasses should say "Graphite is ready".
4. Do it again with the phone locked.
5. Turn the board off during a reply. The phone should notice. After you connect again, nothing old should play.

Then we measure 30 presses in a row with the phone locked. Your goal from the kit stays the same: all 30 are heard, and p95 is under 4 seconds.

## When you want to change something

If a change affects what the phone and the glasses send each other, change `protocol/BLUETOOTH.md` first and tell Michel. Then we change both sides.
