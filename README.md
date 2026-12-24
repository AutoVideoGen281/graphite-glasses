# Graphite

AI glasses that work with your phone. The phone does the AI work; the glasses listen, see and speak.

Working on the board? Read [Start here, Lukas](START-HERE-LUKAS.md) first.

| Folder | What it is | Who |
|---|---|---|
| `app` | The real app, for iPhone and Android. The glasses link and ChatGPT are in `app/modules/graphite` | Michel |
| `ios` | Small iPhone test app | Michel |
| `android` | Small Android test app | Michel |
| `simulator` | "Pretend glasses" for the Mac, for testing a phone without a board | Michel |
| `firmware` | Code for the glasses' board | Lukas |
| `lukas-kit` | Lukas's phone kit, revision 1.2.1, unchanged. The iPhone app and the Mac program use its message and sound code, but not its Bluetooth connection | Lukas |
| `protocol` | How the phone and the glasses talk. Change this first, then the code | Both |

## What works now

**The real app** sets up the glasses: it finds them and pairs, then the person signs in with their own ChatGPT account. After that they can type questions, or hold the glasses' button and ask out loud. The phone turns the voice into text, asks ChatGPT, and speaks the answer through the glasses while ChatGPT is still writing it. Telegram works in the chat and by voice. See [Speaking with the glasses](docs/speech.md) and [the voice report](docs/voice-report.md). The battery and the photos on the home screen are examples, because the glasses don't send them yet.

**The small test apps** do one thing: hold and release the button, and the glasses say "Graphite is ready". The sound is a recording.

There is no camera or wake word yet, and no real board has been tested. The Mac simulator and the [A8 host integration suite](firmware/README.md) exercise different parts of that path.

## How the apps are built

- **Screens:** React Native, made once for both phones.
- **Everything that must work while the phone is locked:** Swift on iPhone and Kotlin on Android. That is the glasses link, the ChatGPT request, and turning speech into text and back.
- **The glasses link is shared.** The small test apps use the same files as the real app, from `app/modules/graphite`.

### ChatGPT

People sign in on OpenAI's own page, in their browser. Their Plus or Pro plan covers the questions. There is no server of ours and no API key. The sign-in is kept encrypted on the phone. The app sends only the open chat, and ChatGPT's only tools are the connectors the person turned on, like Telegram. Nothing is sent from them without the person's OK.

This uses OpenAI's sign-in for open-source apps, so it only fits while this repo is public.

## Tools to install first

| To do this | You need |
|---|---|
| Run the pretend glasses | A Mac with an Apple chip, macOS 14 or newer, and Xcode |
| Build the real app | Everything for the phone you use, plus Node 24. For iPhone also CocoaPods. Run `sh scripts/get-speech.sh` once for the speech library and the voices inside the app. The app downloads the rest itself |
| Build the small iPhone app | Xcode, an Apple ID (free is enough), and an iPhone with iOS 17 or newer |
| Build the small Android app | Android Studio with Android SDK 37.1, Java 17, and a phone with Android 13 or newer |
| Run the phone tests | The pretend glasses and a phone with the app. Python 3 comes with Xcode |

We built everything with Xcode 27.1 on macOS 26. Gradle, which builds the Android app, downloads itself the first time.

## Try it without a board

1. Build the pretend glasses with `simulator/build.sh`, then open `simulator/build/Pretend glasses.app`. Allow Bluetooth when the Mac asks. Its other two modes, Speech to text and Text to speech, compare speech models at the speed of different phones. They need the models in `app/modules/graphite/vendor/lab`, which are not in the repo, and CMake.
2. Install the app on a phone, as below, and open it.
3. The real app finds the glasses by itself. In the small test apps, pick them from the list. They may show up under the Mac's name.
4. On the Mac, hold the round button, ask a question into the Mac's microphone and let go. The answer should play from the Mac, and the window shows how long it took. The small test apps reply with the recording.
5. Turn "Glasses power" off during a reply. The phone should notice, and nothing should play later. Turn it back on, connect again and press once more.

### Install the real app

Connect the phone by cable, then in the `app` folder:

```
npm install
npx expo run:ios --device --configuration Release
npx expo run:android --device --variant release
```

Use the line for your phone. The first build takes a while. On iPhone, set your own team in Xcode first, as below, but in `app/ios/Graphite.xcworkspace`.

### Install the small test app on an iPhone

1. Open `ios/Graphite.xcodeproj` in Xcode.
2. In Xcode's settings, add your own Apple ID under Accounts. Then click Graphite at the top left, open Signing & Capabilities, and choose your name as the team. If Xcode says the bundle identifier is taken, add a word to the end of it.
3. Connect the iPhone by cable, pick it at the top, and press Run.
4. The first time, turn on Developer Mode on the iPhone (Settings, Privacy & Security), and trust your account under Settings, General, VPN & Device Management.

Needs iOS 17 or newer. With a free Apple ID the app stops opening after 7 days. Press Run again to renew it.

### Install the small test app on an Android phone

Needs Android 13 or newer.

1. On the phone, turn on Developer options and USB debugging, then connect it by cable.
2. Run `./gradlew installDebug` in the `android` folder, or open that folder in Android Studio and press Run.

## Tests

`scripts/test.sh` runs everything that doesn't need a phone, except the real app's Android tests. For those, run `npx expo prebuild --platform android` in `app`, then `./gradlew :graphite:testDebugUnitTest` in `app/android`.

With an Android phone plugged in and the small test app open, this presses the button automatically, measures the speed and causes problems on purpose. Close the Pretend glasses window first.

```
python3 simulator/Tests/phone_bench.py speed faults background locked
```

For an iPhone, use `manual speed locked` instead. Connect from the phone when it asks, and lock the phone when the speed test is done. Put the phone's ID from `xcrun devicectl list devices` in `IPHONE`.

## Next

- Test lost connections on the iPhone. Speed and a locked phone are tested.
- On iPhone, let iOS wake the app after closing it to free memory.
- Verify the [A8 voice bench](firmware/README.md) on a matching board and measure locked-phone acoustic latency.
- Test spoken answers with a real board.
- Decide the app size and the voice licences before a release (see [Speaking with the glasses](docs/speech.md#things-to-decide-before-a-release)).
- Real battery level and photos from the glasses.
- Photo editing comes later. It needs a paid OpenAI key, which must never be inside the apps or this repo.

## Licence

[MIT](LICENSE). You can use, change and share this code, as long as you keep the licence text with it.
