# Telegram connector

The assistant can send Telegram messages, with photos and videos, from the person's own Telegram account. It never sends anything by itself: ChatGPT can only *prepare* a message, which shows up in the chat as a card with the recipient, the text and any attachments. Only a tap on **Send** sends it.

## How it works

- **Telegram's official library (TDLib) runs on the phone**, inside the native part of the app (Swift and Kotlin). It talks to Telegram directly. There is no server of ours, and it keeps working while the phone is locked, ready for the glasses' voice turn later.
- **Signing in** happens in Settings › Connectors › Telegram, like on any new Telegram app: phone number, then the code Telegram sends, then the cloud password if the account has one.
- **ChatGPT gets two tools** when Telegram is connected:
  - `find_telegram_chat` finds people and groups by name, @username or phone number. Channels are left out.
  - `prepare_telegram_message` shows the message to the person. It doesn't send it.
- **The Send button** calls the native side, which sends the prepared message and reports *Sending*, *Sent*, *On its way* (no connection yet, Telegram keeps trying) or the reason it failed.
- **Attachments**: the + button in the chat attaches up to 6 photos or videos. ChatGPT sees a small copy of the photos; it can't watch videos. When asked, it attaches them to the Telegram message.
- **No location**: when a photo or video is attached, the app keeps its own copy with the place it was taken removed (GPS and place names in the metadata). The picture and sound aren't re-encoded, and photos stay the right way up. If the place can't be removed, the file isn't attached and the person is told why.

Files: `app/modules/graphite/ios/Telegram/` and `app/modules/graphite/android/src/main/kotlin/com/graphiteglasses/phone/telegram/` (the same three files on each side), `app/src/TelegramScreen.tsx`, and the draft card in `app/src/ChatScreen.tsx`.

## By voice, from the glasses

The same tools work from the glasses. ChatGPT prepares the message, the glasses read it back and ask "Should I send it?", and the phone itself checks the next answer: a plain yes sends it, a plain no or anything else drops it. Attachments aren't offered on the glasses. See [Speaking with the glasses](speech.md#connectors-by-voice). Both the chat and the glasses get their tools from `Connectors`, where future connectors plug in.

## Where TDLib comes from

Telegram publishes TDLib only as source code, so each phone uses a copy compiled on GitHub's public build servers from Telegram's unchanged code:

- **iPhone:** Swiftgram's [TDLibFramework 1.8.71](https://github.com/Swiftgram/TDLibFramework/releases/tag/1.8.71-96f502d3). Run `scripts/get-tdlib.sh` once before building. It checks the download against the published checksum and puts it in a folder git ignores (about 270 MB).
- **Android:** [tdl-coroutines 19.0.0](https://github.com/g000sha256/tdl-coroutines) from Maven Central. Gradle gets it by itself. Only TDLib's own JSON interface is used, the same one as on iPhone.

## Setting it up (once)

1. Go to <https://my.telegram.org>, sign in with your phone number and open **API development tools**.
2. Create an app. Any title and short name work, for example "Graphite" and "graphite". The platform can be "Other".
3. Copy `app/.env.example` to `app/.env.local` and fill in `TELEGRAM_API_ID` and `TELEGRAM_API_HASH`.
4. Run `npx expo prebuild` in `app/`, then build as usual.

`.env.local` and the generated `ios/` and `android/` folders are ignored by git, so the ID and key never reach GitHub. They are still inside the built app, as in every Telegram app; Telegram expects that.

Without them the app builds and runs normally, and the Telegram screen says Telegram isn't in this build.

## Testing without a Telegram account

- **Mac tests:** `sh app/modules/graphite/tests/run.sh` (iPhone code) and the Android unit tests run the whole ask → find → prepare loop against a fake OpenAI and a stand-in Telegram.
- **iPhone simulator:** start the app with `GRAPHITE_FAKE_TELEGRAM=1` (and `GRAPHITE_FAKE_OPENAI` for the fake OpenAI). Any number works, the code is `12345`.
- **Android test builds:** `adb shell run-as com.graphiteglasses.graphite touch files/fake-telegram`, then restart the app.
- **Fake OpenAI on the Android emulator:** run `python3 app/modules/graphite/tests/fake_openai.py 18456 10.0.2.2`, then `adb shell "run-as com.graphiteglasses.graphite sh -c 'echo http://10.0.2.2:18456 > files/fake-openai'"` and `adb shell pm grant com.graphiteglasses.graphite android.permission.ACCESS_LOCAL_NETWORK`, then restart the app. Newer Android blocks an app from reaching the Mac without that permission.
