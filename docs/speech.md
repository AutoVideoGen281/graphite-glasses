# Speaking with the glasses

The wearer holds the button, asks a question and lets go. The phone turns the voice into text, asks ChatGPT, and speaks the answer back through the glasses. Everything except the question's text stays on the phone, and it works while the phone is locked.

Files: `Voice` (the turn), `Speaker` (Piper), `Connectors` and `Whisper` on Android, in `app/modules/graphite/android/src/main/kotlin/com/graphiteglasses/phone/` and `app/modules/graphite/ios/`.

## One spoken turn

1. **Listen.** The glasses send the voice (protocol type 1). A recording that is almost silent gets "I didn't catch that" without going further.
2. **Speech to text.** [whisper.cpp](https://github.com/ggml-org/whisper.cpp) 1.9.6 with the English `base.en` model (q5_1, 60 MB), bundled in the app.
   - The settings that matter:
     - Whisper looks at only the length spoken plus 2 s. With 1 s it repeats itself.
     - One segment, and a token limit tied to the length.
     - 4 threads on Android. On iPhone, 2 threads at utility priority: with 4, iOS starved the app in the background and ended it.
   - Short clips can still make Whisper repeat a sentence ("No. No. No."). The phone keeps one copy.
   - Measured locked: about 0.3–0.6 s on a Galaxy S25 Ultra, 0.6–1 s on an iPhone 15 Pro Max.
   - `small.en` (190 MB) heard every test right but took 1.5–2.4 s on the S25 and 3–9 s on the iPhone, so `base.en` is the default. Its weak spot is short names in noise. Passing contact names to Whisper as a hint is the next idea.
3. **ChatGPT.** The same sign-in as the chat (the person's own plan, no server, no key).
   - The question goes with a note that the answer will be read aloud: one or two short sentences, no lists or links.
   - The last three questions and answers go with it, so "and tomorrow?" makes sense. They are forgotten after five quiet minutes and are never saved.
   - The phone asks for less thinking (`reasoning.effort: low`). If a model refuses that, it asks normally from then on.
4. **Speak while ChatGPT writes.** The text is cut into sentences as it streams in.
   - The first piece goes once it has 30 characters, about a second of speech. Later ones are joined up to about 60 characters, which sounds smoother.
   - Markdown marks are dropped, and a link becomes "a link".
   - Each piece is spoken with [Piper](https://github.com/rhasspy/piper) through [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 1.13.8, and its sound goes to the glasses straight away.
5. **Send the sound.** Glasses that can take an *open reply* get the pieces as they are made and start playing before the end (see [the protocol](../protocol/BLUETOOTH.md#open-reply)). Older glasses get the whole reply at the end, exactly as before. Replies are cut at 12 seconds with a short fade.

If something fails, the glasses say why in one sentence: not signed in, offline, plan limit reached, plan can't be used, ChatGPT busy, or "something went wrong".

## Voices

Settings › Voice has **Female** (Piper `en_US-amy-medium`) and **Male** (`en_US-ryan-medium`). Picking one plays a short sample on the phone. Piper makes speech at 22,050 Hz, which the phone turns into 16 kHz for the glasses. If Piper is missing from a build, the phone's own voice is used.

On the S25, Piper made 7.4 s of speech in 1.2–1.4 s, including loading the voice the first time.

## Connectors by voice

The same connectors as the chat (Telegram for now) work from the glasses. `Connectors` collects the tools of every connected connector. A new connector adds its tools there, and gets the chat and the glasses at once.

Nothing is ever sent without the person's OK. In the chat, that is the Send button. On the glasses:

1. "Send a Telegram message to Anna saying I'm late." ChatGPT finds the chat and *prepares* the message. That only holds it.
2. The glasses read it back and ask "Should I send it?"
3. The next press answers it, and the phone decides by itself, without ChatGPT:
   - A short, plain yes ("yes", "yes, send it", "go ahead", "sure") sends it, and the glasses say "Sent to Anna."
   - A plain no ("no", "don't send it", "never mind") drops it.
   - Anything else is a new question, and the prepared message is dropped. So is an answer more than two minutes later.

On the glasses ChatGPT gets the Telegram tools without attachments.

## Getting the models

The models, voices and libraries are too big for git and are ignored. Run this once before building either app:

```
sh scripts/get-speech.sh
```

It downloads, checks every file against its SHA-256, and puts them where the builds look:

| What | Where it comes from | Size in the app |
|---|---|---|
| whisper.cpp 1.9.6, built for iPhone by the script, and with CMake for Android | ggml-org/whisper.cpp source | about 2 MB |
| `ggml-base.en-q5_1.bin` | Hugging Face, ggerganov/whisper.cpp | 60 MB |
| sherpa-onnx 1.13.8 (Android libraries, iPhone static framework, Kotlin and Swift wrappers) | k2-fsa/sherpa-onnx releases | 5 MB plus ONNX Runtime, 22 MB |
| Voices `amy` and `ryan` (medium) | sherpa-onnx's Piper voice packs | 63 MB each |
| espeak-ng data, English only | the same voice pack, trimmed from 18 MB | 1.7 MB |

sherpa-onnx 2.0 dropped espeak-ng, which Piper voices need, so we stay on 1.13.8.

## Things to decide before a release

- **App size.** The Android app is 372 MB and the iPhone app 304 MB, mostly the two voices and Whisper. Downloading the voice the person picks on first use would save about 60 MB.
- **Licences.** The code here is MIT, but what we bundle is not all as free:
  - espeak-ng, which turns text into sounds for Piper, is **GPL-3.0**. That is fine while this repo is open source. A closed app would need another phonemizer or a licence check.
  - The Male voice, Ryan, is **CC BY-NC-SA 4.0**: no commercial use. It has to be replaced before selling anything.
  - The Female voice, Amy, has no clear licence in its source. Check it before release.
  - whisper.cpp, the Whisper models, sherpa-onnx and ONNX Runtime are MIT or Apache 2.0.
- **iPhone background time.** iOS gives about 30 s once a turn starts. A Telegram turn with two tool calls took about 10 s of ChatGPT time on the S25.
