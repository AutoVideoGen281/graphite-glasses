# Sending WhatsApp messages from the glasses

Research from December 2026. The goal: a normal user says "send a WhatsApp to Sara saying I'm late" and it goes to Sara, from the user's own WhatsApp, with the phone locked in a pocket. Sara can be anyone in their contacts.

## The short answer

WhatsApp has no public way for another app to send messages from a person's own account. Every reliable route goes through something the phone already trusts: the phone's own assistant (Siri or Gemini), or WhatsApp's own notifications.

## Ruled out

| Route | Why not |
|---|---|
| [WhatsApp Business Cloud API](https://developers.facebook.com/documentation/business-messaging/whatsapp/messages/send-messages) | Messages come from a business number (ours), not from the user. To write first, you need [pre-approved templates](https://developers.facebook.com/documentation/business-messaging/whatsapp/templates/overview), the recipient must have opted in, and each message is billed. It also needs a server, and we have none. It is built for companies talking to customers. |
| Unofficial libraries (Baileys, whatsapp-web.js) | They pose as a linked WhatsApp Web device. This breaks WhatsApp's terms, and the account can be [banned without warning](https://whatsapp.checkleaked.cc/blog/whatsapp-cloud-api-vs-unofficial). They also need a server running all the time. We can't do that to customers. |
| WhatsApp MCP servers and hosted "unofficial WhatsApp API" services | Same libraries underneath, so the same ban risk. [Bans are reported](https://github.com/tulir/whatsmeow/issues/810) even for people only replying, by hand or with an AI. A hosted service also holds a live session on the customer's WhatsApp and can read every chat. Fine for a private demo on a spare number, not for customers. |
| Making our app the phone's default assistant (Android) | Might unlock more of WhatsApp, but nobody wants to replace Gemini or Siri. We don't need it to start our app: the glasses already wake it over Bluetooth. |
| What Meta's glasses do | Meta owns WhatsApp, so their glasses use a [private integration](https://faq.whatsapp.com/836703167795647). Nobody else can use it. |

## What does work

### 1. Hand off to Siri or Gemini through the glasses (iPhone and Android)

When paired as a normal Bluetooth headset, the glasses can ask the phone to start its own assistant, the way AirPods and car kits do. Bluetooth calls this "voice recognition" in the hands-free profile (HFP). The user then speaks to Siri or Gemini through the glasses:

- Siri can send WhatsApp messages to anyone in your contacts. With "Allow Siri when locked" on, it works with the phone locked.
- Gemini can [send WhatsApp messages from a locked phone](https://support.google.com/gemini/answer/14576209) once two settings are on. Google acknowledges a [current bug](https://androidauthority.com/gemini-voice-commands-texting-bug-3746901) where some sends stall.
- Our chip, the ESP32-S31, [supports classic Bluetooth with HFP and A2DP](https://docs.espressif.com/projects/esp-idf/en/latest/esp32s31/api-reference/bluetooth/classic_bt.html), so the hardware can do this.

**Good:** works for any contact, on both phones, locked, fully allowed.
**Bad:** for that moment it is Siri or Gemini answering, not our assistant. Some iOS versions have been [unreliable](https://developer.apple.com/forums/thread/662154) when a non-Apple headset starts Siri, so we must test it on real phones.

### 2. Our own assistant replies to incoming messages (Android only)

Android lets an app with notification access see new WhatsApp messages and [reply through the notification's reply button](https://developer.android.com/reference/android/service/notification/NotificationListenerService). It works with the phone locked. The blueprint already plans this.

**Good:** our assistant reads the message out and sends the reply itself.
**Bad:** it only reaches chats that have just written to you, not someone new.

### 3. Our own assistant starts a new chat (Android, risky)

An Android accessibility service can open the chat with a link (`wa.me/<number>?text=...`) and press Send for the user. It works, but:
- it breaks whenever WhatsApp changes its screens;
- Google Play limits accessibility services that are not built for accessibility, so the app could be rejected (we need to check the current policy);
- the phone has to be awake to do it.

### 4. Open the chat with the message typed (iPhone and Android)

The app opens WhatsApp with the message already filled in, and the user presses Send. It needs the phone unlocked and in hand, so it does not fit the glasses. It is only a fallback.

On iPhone, WhatsApp's Shortcuts action "Send Message" exists, but it [fails for some people](https://discussions.apple.com/thread/256109165) and our app cannot run it from the background.

## Recommendation

1. **Start with route 1 (Siri / Gemini handoff) on both phones.** It is the only reliable, allowed way to message anyone from a locked phone. A gesture on the glasses (for example a double press) hands over to the phone's assistant, separate from the hold-to-talk that goes to our ChatGPT assistant.
2. **Add route 2 on Android** so our own assistant can read new WhatsApp messages and answer them.
3. **Leave route 3 as an Android experiment** until we've checked Google Play's policy.
4. **Prove route 1 first:** once there is a board (any ESP32 with classic Bluetooth will do), make it act as a hands-free headset and start Siri on an iPhone and Gemini on an Android phone, with the phone locked. This is firmware work for Lukas's side.

## Decision for the team

Is it fine that "message anyone" goes through Siri or Gemini? The alternative is building it ourselves only on Android, with the Play Store risk above.
