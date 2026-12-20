# Graphite

AI glasses that work with your phone. The phone does the AI work; the glasses listen, see and speak.

Working on the board? Read [Start here, Lukas](START-HERE-LUKAS.md) first.

| Folder | What it is | Who |
|---|---|---|
| `ios` | iPhone app | Michel |
| `android` | Android app | Michel |
| `simulator` | "Pretend glasses" for the Mac, for testing a phone without a board | Michel |
| `firmware` | Code for the glasses' board | Lukas |
| `lukas-kit` | Lukas's phone kit, revision 1.2.1, unchanged. The iPhone app and the Mac program use its message and sound code, but not its Bluetooth connection | Lukas |
| `protocol` | How the phone and the glasses talk. Change this first, then the code | Both |

## What works now

One small test: hold and release the button, and the glasses say "Graphite is ready". The sound is a recording. There is no AI, camera or wake word yet, and no real board has been tested. Both apps work over real Bluetooth with the pretend glasses, also with the phone locked.

## How the apps are built

This is the plan. Today there are two small native test apps.

- **Screens:** React Native, made once for both phones.
- **Everything that must work while the phone is locked:** Swift on iPhone and Kotlin on Android. That is the glasses link, the ChatGPT request, and turning speech into text and back.

## Tools to install first

| To do this | You need |
|---|---|
| Run the pretend glasses | A Mac with an Apple chip, macOS 14 or newer, and Xcode |
| Build the iPhone app | Xcode, an Apple ID (free is enough), and an iPhone with iOS 17 or newer |
| Build the Android app | Android Studio with Android SDK 37.1, Java 17, and a phone with Android 13 or newer |
| Run the phone tests | The pretend glasses and a phone with the app. Python 3 comes with Xcode |

We built everything with Xcode 27.1 on macOS 26. Gradle, which builds the Android app, downloads itself the first time.

## Try it without a board

1. Build the pretend glasses with `simulator/build.sh`, then open `simulator/build/Pretend glasses.app`. Allow Bluetooth when the Mac asks.
2. Install the app on a phone, as below, and open it.
3. Pick the glasses on the phone. They may show up under the Mac's name.
4. On the Mac, hold the round button and let go. The Mac should speak, and show how long the reply took.
5. Turn "Glasses power" off during a reply. The phone should notice, and nothing should play later. Turn it back on, connect again and press once more.

### Install on an iPhone

1. Open `ios/Graphite.xcodeproj` in Xcode.
2. In Xcode's settings, add your own Apple ID under Accounts. Then click Graphite at the top left, open Signing & Capabilities, and choose your name as the team. If Xcode says the bundle identifier is taken, add a word to the end of it.
3. Connect the iPhone by cable, pick it at the top, and press Run.
4. The first time, turn on Developer Mode on the iPhone (Settings, Privacy & Security), and trust your account under Settings, General, VPN & Device Management.

Needs iOS 17 or newer. With a free Apple ID the app stops opening after 7 days. Press Run again to renew it.

### Install on an Android phone

Needs Android 13 or newer.

1. On the phone, turn on Developer options and USB debugging, then connect it by cable.
2. Run `./gradlew installDebug` in the `android` folder, or open that folder in Android Studio and press Run.

## Tests

`scripts/test.sh` runs everything that doesn't need a phone.

With an Android phone plugged in and Graphite open, this presses the button automatically, measures the speed and causes problems on purpose. Close the Pretend glasses window first.

```
python3 simulator/Tests/phone_bench.py speed faults background locked
```

For an iPhone, use `manual speed locked` instead. Connect from the phone when it asks, and lock the phone when the speed test is done. Put the phone's ID from `xcrun devicectl list devices` in `IPHONE`.

## Next

- Test lost connections on the iPhone. Speed and a locked phone are tested.
- On both phones, reconnect by itself when the app opens. On iPhone, also let iOS wake the app after closing it to free memory.
- Add the firmware and confirm the open points in `protocol/BLUETOOTH.md`.
- Spoken AI answers instead of the recording. People sign in with their own ChatGPT account, and their Plus or Pro plan covers the questions. Speech to text and text to speech run on the phone. There is no server of our own.
- Real app screens in React Native, on top of the native parts we have now.
- Photo editing comes later. It needs a paid OpenAI key, which must never be inside the apps or this repo.

## Licence

[MIT](LICENSE). You can use, change and share this code, as long as you keep the licence text with it.
