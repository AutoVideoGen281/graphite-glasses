# Graphite

AI glasses that work with your phone. The phone does the AI work; the glasses listen, see and speak.

| Folder | What it is | Who |
|---|---|---|
| `ios` | iPhone app | Michel |
| `android` | Android app | Michel |
| `simulator` | "Pretend glasses" for the Mac, for testing a phone without a board | Michel |
| `firmware` | Code for the glasses' board | Lukas |
| `lukas-kit` | Lukas's phone kit, revision 1.2.1, unchanged. The iPhone app and the Mac program use it directly | Lukas |
| `protocol` | How the phone and the glasses talk. Change this first, then the code | Both |

## What works now

One small test: hold and release the button, and the glasses say "Graphite is ready". The sound is a recording. There is no AI, camera or wake word yet, and no real board has been tested. Android works over real Bluetooth with the pretend glasses, also in the background and with the phone locked.

## Try it without a board

1. Build the pretend glasses with `simulator/build.sh`, then open `simulator/build/Pretend glasses.app`. Allow Bluetooth when the Mac asks.
2. Install the app on a phone, as below, and open it.
3. Pick "Graphite" on the phone and connect. On iPhone, first tap "I just turned them on".
4. On the Mac, hold the round button and let go. The Mac should speak, and show how long the reply took.
5. Turn "Glasses power" off during a reply. The phone should notice, and nothing should play later. Turn it back on, connect again and press once more.

### Install on an iPhone

1. Open `ios/Graphite.xcodeproj` in Xcode.
2. In Xcode's settings, add your Apple ID. Then choose your team under Graphite, Signing & Capabilities.
3. Connect the iPhone by cable, pick it at the top, and press Run.
4. The first time, turn on Developer Mode on the iPhone (Settings, Privacy & Security), and trust your account under Settings, General, VPN & Device Management.

With a free Apple ID the app stops opening after 7 days. Press Run again to renew it.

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

## Next

- Test the iPhone with the pretend glasses, and make its replies as fast as Android's.
- Add the firmware and confirm the open points in `protocol/BLUETOOTH.md`.
- Real app screens, and spoken AI answers instead of the recording. The AI key must stay on a server, never inside the apps or this repo.
