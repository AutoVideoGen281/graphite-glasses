# Speaking with the glasses

The wearer holds the button, asks a question and lets go. The phone turns the voice into text, asks ChatGPT, and speaks the answer back through the glasses. Everything except the question's text stays on the phone, and it works while the phone is locked.

Files: `Voice` (the turn), `Hearer` (speech to text), `Speaker` (text to speech), `Models` (the downloads) and `Connectors`, on Android in `app/modules/graphite/android/src/main/kotlin/com/graphiteglasses/phone/` and on iPhone in `app/modules/graphite/ios/`. The choosers in Settings are `app/src/VoiceChooser.tsx`, `VoiceLevel.tsx` and `Hearing.tsx`.

## One spoken turn

1. **Listen.** The glasses send the voice (protocol type 1), up to 5 minutes. Then they stop recording by themselves, so a button pressed in a pocket doesn't record for hours. A recording that is almost silent gets "I didn't catch that" without going further.
2. **Speech to text.** NVIDIA's [Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) (English). Android runs it with [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 1.13.8 on 2 threads of the processor, and the iPhone on its [Neural Engine](#iphone-the-neural-engine). It is the only one, with no choice in Settings.
   - It is a 661 MB download on Android and 464 MB on the iPhone (see [Downloads](#downloads)). Until it is there, the glasses say so out loud.
   - It takes about 0.13 s for a short question on a Galaxy S25 Ultra. It replaced Whisper `base.en`, which took about 0.3 to 0.6 s and got more names and rare words wrong.
   - It takes about 1.5 s to load, so it loads when the first piece of voice arrives, while the wearer is still talking. The models leave memory after five quiet minutes.
   - **Long questions** become text while the wearer is still talking (`Parts`). From 12 seconds on, the phone cuts at the next pause, and at 25 seconds even without one, at the quietest spot. When the button is let go, only the last part is left. Shorter questions are heard whole.
   - Cutting cost at most one extra wrong word in 222 on the Mac, in three passages of about a minute each, spoken by computer voices, two of them with loud noise. The last part took 0.2 to 0.4 s there instead of 2 to 2.9 s for the whole recording. On an S25 a part of 10 seconds takes about 0.4 s to hear with the screen on, and 1.3 s locked. Not yet tried with real voices.
3. **ChatGPT.** The same sign-in as the chat (the person's own plan, no server, no key).
   - The question goes with a note that the answer will be read aloud: one or two short sentences, no lists or links. If the person asks for more, like an explanation or a story, it may be up to about 120 words, which is roughly 50 seconds. Older glasses are always asked for the short version.
   - The last three questions and answers go with it, so "and tomorrow?" makes sense. They are forgotten after five quiet minutes and are never saved.
   - The phone asks for less thinking (`reasoning.effort: low`). If a model refuses that, it asks normally from then on.
4. **Speak while ChatGPT writes.** The text is cut into sentences as it streams in.
   - The first piece goes once it has 30 characters, about a second of speech. Later ones are joined up to about 60 characters, which sounds smoother. A first sentence longer than 80 characters starts at a comma, so the wearer doesn't wait for all of it.
   - Markdown marks are dropped, and a link becomes "a link".
   - ChatGPT is asked to write numbers and units as words, because every voice trips over things like "km/h". Supertonic also misreads numbers like 8,849, so the phone turns those into words itself.
   - Each piece is spoken in the chosen voice (see [Voices](#voices)), and its sound goes to the glasses straight away.
5. **Send the sound.** Glasses that can take an *open reply* get the pieces as they are made and start playing before the end (see [the protocol](../protocol/BLUETOOTH.md#open-reply)). Older glasses get the whole reply at the end, exactly as before. A reply is cut at 60 seconds with a short fade, or at 12 seconds on older glasses. [How long a turn can be](../protocol/BLUETOOTH.md#how-long-a-turn-can-be) has the details.

**The connection to ChatGPT** opens when the button is pressed, and is checked again every 30 seconds or so while the wearer talks (`warm`). After a quiet while in a locked phone, Wi-Fi can need several seconds to answer: an S25 once took over 6 s, and the question failed. If the connection is lost before ChatGPT has said anything, the phone waits a second and tries once more (`again`). It never asks twice once an answer has begun.

If something fails, the glasses say why in one sentence: not signed in, offline, plan limit reached, plan can't be used, ChatGPT busy, or "something went wrong".

## Voices

Settings › Voice has **Female** and **Male**, and three levels. A level is chosen by sliding a lens along a line of sound that gets finer from left to right.

| In Settings | Model | Female, male | Size | Where |
|---|---|---|---|---|
| Quick | [Piper](https://github.com/rhasspy/piper) medium | `amy`, `ryan` | 63 MB each | In the app |
| Smooth | [Supertonic 3](https://huggingface.co/Supertone/supertonic-3), int8, 8 steps (5 with the screen off on Android) | Female 1, Male 1 | 145 MB, iPhone 136 MB | Downloaded |
| Lifelike | [Kokoro 1.0](https://huggingface.co/hexgrad/Kokoro-82M), full precision | `af_heart`, `am_michael` | 360 MB | Downloaded |

- **Samples.** The six samples are recordings inside the app (`ios/Assets/speech/samples`, used by both phones), made by the same models. So a level can be heard before it is downloaded.
- **Fallback.** A level that isn't on the phone, or doesn't load, is never used: the glasses keep the voice they had, or use Quick. If Quick is missing from a build, the phone's own voice is used.
- **Slow phones.** The phone measures how long each voice takes compared to how long it speaks. Above 0.85, Settings says that answers may pause.

How long each takes to make one second of speech on a Galaxy S25 Ultra. Locked, Android gives apps only the slower cores, and that is how the glasses are mostly used:

| | Screen on | Locked, power saving on |
|---|---|---|
| Quick | 0.05 s | 0.06 to 0.28 s |
| Smooth | 0.21 to 0.26 s | 0.5 s with 5 steps, 0.75 s with 8 |
| Lifelike | 0.55 s, or about 1 s with power saving on | 1.05 s |

So **Lifelike can pause in a locked phone**, even on an S25. In whole spoken turns there, the first word came 8 to 14 s after the button was let go, and one answer of two paused once. Smooth paused once in some answers with 8 steps while locked, so Android uses 5 when the screen is off. More threads didn't help it. Kokoro runs on four threads when the screen is off (1.75 s with two) and everything else on two. Android's performance hints made no difference.

### iPhone: the Neural Engine

In the background, iOS keeps an app on slow cores, whatever priority it asks for, and **ends one that uses more than 48 s of processor time in 60 s**. That really happened in a measuring run. So on the iPhone, listening (`Parakeet.swift`) and Smooth (`Smooth.swift`) run on the Neural Engine through Core ML. They are the same models, converted by [FluidInference](https://huggingface.co/FluidInference).

An iPhone 15 Pro Max, for one second of sound. "Processor" is time summed over all cores:

| | Screen on | Processor, screen on | Background or locked | Processor, there |
|---|---|---|---|---|
| Smooth, before | 0.55 s | not measured | 2.0 s | 2.5 s (with 5 steps) |
| **Smooth, Neural Engine** | 0.013 s | 0.005 s | 0.04 to 0.07 s, locked | 0.02 to 0.05 s |
| Listening, before | 0.07 s | not measured | 0.32 s | 0.63 s, and 6 s to load |
| **Listening, Neural Engine** | 0.03 to 0.1 s | not measured | about 0.14 s for a 2 s question, locked | not measured |
| Quick (processor) | 0.12 s | not measured | 0.42 s | 0.83 s |

- **Quality.** Smooth has the same two voices and 8 steps, also when locked. Listening got 0 of 244 words wrong on clean speech, like before, and 2 of 222 and 2 of 221 with noise as loud as the voice, against 1 and 1 before (on the Mac, computer voices).
- **Limits.** `Parakeet` hears 15 s at a time and cuts longer parts where they are quietest. `Smooth` speaks up to 118 letters at a time, cut after a sentence, a comma or a word, and shortens the silence the model leaves around each piece.
- **After a download, and after every new version of the app,** iOS prepares the models for the phone. That took 44 to 51 s for listening and 20 s for Smooth. So it starts as soon as the files are there or the app runs. A question asked meanwhile gets "I'm still getting ready after an update" in the phone's own voice. After that, both load in under a second when the app starts again, and listening in about 1.4 s when the phone is locked.
- **Quick and Lifelike** still use the processor. In the background Lifelike becomes Smooth, or Quick when Smooth isn't on the phone. When Quick gets near iOS's limit, the phone's own voice says the rest (`Speaker.spent`). This rule hasn't been tried on a phone yet.
- **iOS 18** is needed for these models. Every iPhone with iOS 17 can have it.
- **Apple's permission.** Apple says an app in the background needs the entitlement `com.apple.developer.background-tasks.continued-processing.inference` for the Neural Engine since iOS 27 ([Apple](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.background-tasks.continued-processing.inference)). On iOS 27.2.1 an app without it, signed for development, worked just as fast. The app doesn't have it yet. **Add it before a release**, because iOS may start to insist. It needs a paid developer account. In Xcode 27.1 the project has to be opened once in the Xcode window first, or `xcodebuild` says the entitlement isn't valid.
- **Not used:** Apple's own listening (`SpeechTranscriber`, iOS 26) and voice also work in the background and hardly use our processor time. But the listening got 9 of 222 words wrong in loud noise, and the voice sounds more robotic.

### Long turns on the S25, 23 December 2026

Whole spoken turns with the pretend glasses, computer-spoken questions, the Smooth voice and power saving on. "Wait" is from letting go of the button to the first sound.

| Question | Phone | Wait | Answer | Pauses |
|---|---|---|---|---|
| 2 s | Screen on | 6.1 s | 9 s | 0 |
| 26 s | Screen on | 4.4 s | 47 s | 0 |
| 65 s, 6 pieces lost | Screen on | 6.6 s | 43 s | 0 |
| 283 s, 8 pieces lost | Locked, 8 steps | 8.4 s | 46 s | 1 |
| 2 s | Locked, 5 steps | 7.0 s | 9 s | 0 |
| 26 s | Locked, 5 steps | 6.4 s | 46 s | 0 |
| 65 s | Locked, 5 steps | 9.8 s | 42 s | 0 |

Most of the wait is ChatGPT: its first words took 2 to 5 s. After four quiet minutes locked, the connection was open 4 s before the question ended. With the internet gone at the end of the question and back half a second later, the second try got the answer. With no internet at all, the glasses said so after 3.3 s. Starting a new question in the middle of a long one, losing the connection in the middle, and interrupting a long answer all worked. Older glasses (8 and 12 seconds) still work with this app. A Telegram message was prepared, confirmed with a spoken yes and really sent, all with the phone locked. Not tried: Lifelike with long answers, and a real microphone.

The iPhone 15 Pro Max with Smooth, the same day. The first column is before listening and Smooth moved to the Neural Engine:

| Question | Before, app open | App open | Locked | Answer | Pauses |
|---|---|---|---|---|---|
| 2 s | 5.4 to 6.8 s | 6.0 s | 4.9 s | 6 to 9 s | 0 |
| 26 s | 6.7 and 7.4 s | 3.9 s | 4.0 s | 39 to 47 s | 0 |
| 65 s | 8.8 s | 3.8 s | 4.1 s | 37 to 40 s | 0 |
| 283 s | not tried | not tried | 4.5 s | 39 s | 0 |

The locked 2 s question came after almost half an hour without one, so the models had to load again. ChatGPT's first words took 2 to 5 s of each wait and vary from turn to turn. Hearing the last part took 0.2 to 0.3 s.

Before that, a 65 s question had once waited 50 s: the iPhone confirmed every 20th piece, so sound came barely faster than it plays, and the glasses waited for all of it. It now confirms every 200th, which brings about 150 instead of 120 pieces a second, and the glasses start with a few seconds in hand on a slow connection.

## Downloads

`app/modules/graphite/ios/Assets/speech/models.json` lists every file, for both phones: a fixed version on Hugging Face, its size and its SHA-256. `iphone.json` next to it replaces listening and Smooth on the iPhone. When a new version of a model is complete, the old one's files are removed. A model is used only once all its files have been checked.

- **Listening** starts by itself, but only on Wi-Fi. On mobile data the person starts it in Settings › Voice. The home screen shows how far it is.
- **Voices** start when the person taps Download, on any connection.
- **Breaks.** A download goes on where it stopped, also after the app was closed or updated. After five tries the person sees why it stopped, and it goes on by itself when the connection is back.
- **Android** downloads in the app's own process. **iPhone** uses a background session, so iOS goes on while the app is closed.
- They are kept out of backups.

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
| sherpa-onnx 1.13.8 (Android libraries, iPhone static framework, Kotlin and Swift wrappers) | k2-fsa/sherpa-onnx releases | 5 MB plus ONNX Runtime, 22 MB |
| Voices `amy` and `ryan` (medium) | sherpa-onnx's Piper voice packs | 63 MB each |
| espeak-ng data, English only. Piper and Kokoro share it | the same voice pack, trimmed from 18 MB | 1.7 MB |

sherpa-onnx 2.0 dropped espeak-ng, which these voices need, so we stay on 1.13.8.

## Things to decide before a release

- **Where the downloads live.** They come straight from Hugging Face pages of the sherpa-onnx author and FluidInference. Before a release they should be on a server of our own, so they can't disappear.
- **Cheap phones.** With both loaded, the app used about 1.4 GB on the S25. Parakeet needs about 830 MB of memory and Kokoro about 780 MB. Phones with 4 GB or less may not manage. Parakeet 110M (129 MB) is the smaller choice for them, but it gets more names wrong.
- **Licences.** The code here is MIT, but what we bundle is not all as free:
  - espeak-ng, which turns text into sounds for Piper and Kokoro, is **GPL-3.0**. That is fine while this repo is open source. A closed app would need another phonemizer or a licence check.
  - The Male voice, Ryan, is **CC BY-NC-SA 4.0**: no commercial use. It has to be replaced before selling anything.
  - The Female voice, Amy, has no clear licence in its source. Check it before release.
  - Parakeet is **CC BY 4.0**: the app has to credit NVIDIA. That credit isn't in the app yet.
  - Supertonic 3's model is under **OpenRAIL-M**, which has rules about use. Read them before a release.
  - Kokoro, sherpa-onnx and ONNX Runtime are Apache 2.0 or MIT.
- **iPhone background time.** iOS gives about 30 s once a turn starts. A Telegram turn with two tool calls took about 10 s of ChatGPT time on the S25.
