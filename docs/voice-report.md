# Voice, open replies and connectors: report

21 December 2026. Branch `speech-check`.

## Update, 23 December 2026

The rest of this report describes the version of 21 December. [Speaking with the glasses](speech.md) is up to date. Since then:

- **Hearing:** Parakeet v2 replaced Whisper on both phones. It makes far fewer mistakes, also in noise.
- **Voices:** three levels in Settings (Quick, Smooth, Lifelike), each female or male, with a preview.
- **Longer turns:** 5 minutes for a question and 60 seconds for an answer. This changed `Wire.h` and the sketch, see [the firmware notes](../firmware/README.md#longer-turns--23-december-2026).
- **iPhone:** hearing and Smooth run on the Neural Engine, because iOS ends an app that uses the processor too much in the background.
- **Telegram:** a real message was sent by voice from a locked S25. On the iPhone, a message and its "yes" were heard with the app in the background.

| Tested with | S25 Ultra | iPhone 15 Pro Max |
|---|---|---|
| Locked, questions from 2 s to almost 5 minutes | Yes, with Smooth: 6 to 10 s, one pause in four answers | Yes, with Smooth: 4 to 5 s until the first words, no pauses |
| Lifelike, locked | Pauses | Not tested |
| Quick, locked | Not since longer turns | Not tested |

**No real board has been tested yet, and the firmware for longer turns hasn't been compiled for the ESP32.**

## What changed

1. **Spoken answers.** The glasses' voice goes through Whisper on the phone, then ChatGPT, then a Piper voice, instead of the "Graphite is ready" recording. See [Speaking with the glasses](speech.md).
2. **A voice setting.** Settings › Voice: Female (Amy) or Male (Ryan), with a sample when picked.
3. **Speaking while ChatGPT writes.** Sentences are spoken as they arrive, and their sound leaves for the glasses at once.
4. **Open reply, in the protocol and the firmware.** The glasses can start playing before the phone knows how long the answer is. [protocol/BLUETOOTH.md](../protocol/BLUETOOTH.md#open-reply) describes it, and the firmware, the pretend glasses and both phone links follow it. Older glasses and phones behave exactly as before.
5. **Connectors by voice.** Telegram works from the glasses. A prepared message waits for a spoken yes, checked on the phone. `Connectors` on each phone is where future connectors plug in, for the chat and the glasses at once.
6. **A short memory.** The last three questions and answers go with the next question, for five minutes.
7. **Pretend glasses with a microphone.** Holding the button in the Mac app now records the Mac's microphone, and open replies play as they arrive.

## For Lukas: the firmware change

All in `firmware/GraphiteA7/GraphiteA7.ino`. `lukas-kit` is unchanged. `Wire.h` was unchanged on 21 December; the longer turns changed it on the 23rd.

- READY (14) sets content bit 0: "I can take an open reply".
- Reply pieces (3) may come with `n` = 0. The new type 20 gives the total once the phone has it.
- **Start:** playback starts once 65 pieces are in hand in a row, and they arrived at least as fast as they play (at most 9 ms each). Otherwise the board waits for type 20 and uses your existing rule. *Changed on 23 December: when pieces come slower, it now starts with a few more seconds in hand instead of waiting for everything (see [the firmware notes](../firmware/README.md)).*
- **Running dry:** if playback reaches a piece that isn't there, it pauses until 40 pieces (0.4 s) are in hand, instead of stuttering 10 ms at a time.
- **Repairs:** types 15 and 19 work with `n` = 0. After a lull, type 15 also brings back a lost type 20.
- **Switch:** `GRAPHITE_OPEN_REPLY 0` builds a board that behaves exactly like revision 1.2.1. The tests build both.

Please check on the real board: the 65-piece start and the 9 ms rule, and how the pause sounds through the amplifier.

## Tests

All of these pass. `scripts/test.sh` runs most of them. Also run `bash firmware/tests/run.sh --android`, and `./gradlew :graphite:testDebugUnitTest` in `app/android` after `npx expo prebuild --platform android`.

| Suite | What it covers | Result |
|---|---|---|
| Firmware smoke test (`firmware/autoplay.cpp`) | The sketch on a virtual board. 8 earlier checks, plus 4 new ones: an open reply starts before its total, a slow one waits for the total, running dry refills 0.4 s, a gap is asked for with `n` = 0 | 12 pass |
| Firmware with both phones (`firmware/tests/exchange.py`) | The real sketch against the real Swift and Kotlin links, 8 scenarios each, against a 1.2.1 board (exact reference bytes) and an open-reply board (same sound, `n` = 0, then the total) | 32 pass |
| Simulator (`simulator/Tests`) | Pretend glasses against the Swift link. The new checks cover streamed sound with pauses, early start, a stall, a lost total, and old glasses getting exactly the old messages | 26 pass |
| Android link (`android/.../LinkTest.kt`) | 3 new: open pieces match the reference sound, pieces leave as sound is made, old glasses get the reference bytes even when sound comes in parts | 16 pass |
| Real app, Android (`app/modules/graphite/android/src/test`) | ChatGPT and Telegram against a fake OpenAI, plus 2 new: the yes/no reader and the sentence cutter | 11 pass |
| Real app, iPhone (`app/modules/graphite/tests`) | ChatGPT, Telegram and attachments against a fake OpenAI | 65 pass |
| Lukas's kit checks | Unchanged | 47 pass |
| Bench scripts (`firmware/bench`) | Unchanged | 24 pass |

The firmware suite's Android half needs `kotlinc`. Without it, put the Kotlin compiler that Gradle already downloaded on the path, or install it with Homebrew.

Both apps build: Android (release APK) and iPhone (release, signed with a free Apple ID).

## Measured on the Galaxy S25 Ultra

These are the S25 Ultra and the Mac pretend glasses over real Bluetooth, with recorded questions played into the pretend glasses. "After release" includes the pretend glasses sending the voice after the button goes up, about 1 to 1.5 s. Real glasses send it while the person talks.

| Question | Phone heard it | ChatGPT's first text | First sound ready | Glasses start playing, after release | Answer length | Stalls |
|---|---|---|---|---|---|---|
| How does a rainbow form? | 0.13 s | 2.0 s | 2.5 s | 3.7 s | 7.6 s | 0 |
| How does a rainbow form? (less thinking) | 0.13 s | 2.6 s | 3.0 s | 4.4 s | 7.0 s | 0 |
| Three fun facts about octopuses | 0.29 s | 3.2 s | 4.7 s | 6.2 s | 4.5 s | 0 |
| Tallest mountain | 0.17 s | 2.9 s | 3.8 s | 5.2 s | 5.9 s | 0 |
| Telegram message to a test contact | 0.31 s | 10.2 s | 10.6 s | 13.3 s | 2.9 s | 0 |
| "No" to "Should I send it?" | 0.13 s | not asked: the phone decides | not measured | not measured | 1.3 s | 0 |

Before this change, the S25 played the tallest-mountain answer 8.1 s (locked) to 11.6 s (unlocked) after release, because the glasses waited for the whole answer.

What the numbers say:

- **ChatGPT's first words are now most of the wait:** 2 to 3 s for a plain question.
- **Telegram is the slowest:** about 10 s, because ChatGPT looks up the chat and prepares the message first.
- **Less thinking:** asking for it made no clear difference in three tries. It stays on, since a spoken answer doesn't need much.
- **Locked:** earlier today, before streaming, the locked S25 answered in 6.7–8.1 s. Streaming hasn't been measured locked yet.

## Problems found and fixed today

- **Asking too early.** ChatGPT sometimes asked "Should I send it?" *before* preparing the message, so a "yes" would have gone back to ChatGPT. The glasses instructions now say to prepare first. The phone logs every prepared message.
- **"No" heard ten times.** Whisper turned a 0.4 s "No." into "No." ten times, which didn't count as a plain no. Repeated sentences are now dropped, and the token limit for short clips is lower.
- **The iPhone build couldn't find sherpa-onnx.** Its download names the framework differently from the library inside. `get-speech.sh` renames it.
- **"Not reconnecting" after a reinstall.** This was mostly the Android app not running after the reinstall. The Mac pretend glasses also miss a phone leaving, because macOS doesn't tell them. Real firmware gets the disconnect.

## Still open

- Lifelike and Quick on a locked iPhone.
- Apple's permission for the Neural Engine in the background, before a release. It needs a paid developer account (see [the iPhone section](speech.md#iphone-the-neural-engine)).
- A real board: the open reply's start and pause rules, and the full voice turn through the amplifier.
- App size, and the espeak-ng and Ryan licences, before anything is sold. See [Speaking with the glasses](speech.md#things-to-decide-before-a-release).
- Short names in noise (a three-letter contact name was once heard wrong). Next idea: compare what was heard with the Telegram contact names.
- The wake word, and showing voice turns in the app's chat history.
