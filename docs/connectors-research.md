# Connectors for the assistant

Research from December 2026. Which services the assistant can use, sorted by what it takes to build them:

1. **Free, and no server of ours.** We can build it now.
2. **Possible, but it costs money.** A paid API, a paid security review, or a small server.
3. **Not possible the normal way.** There is no allowed API, so we need a trick.

## First, what ChatGPT allows us

The app signs in with the person's ChatGPT plan ([token sharing for open-source apps](https://developers.openai.com/siwc/token-sharing-open-source)). On that route, [OpenAI's limits page](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) and [models page](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) say:

- **Our own tools work.** ChatGPT can ask the phone to run a tool, and the phone sends the result back. That is how Telegram already works.
- **Web search works**, run by OpenAI and paid by the plan, but "subject to model and account policy". We need to test it on a real plan.
- **ChatGPT's own connectors do not.** Gmail, Drive, Calendar and other apps the person connected at chatgpt.com are not reachable, and neither are hosted MCP servers, file search, code interpreter or image generation.
- **The plan has limits.** Plus has a five-hour limit shared with every other app that uses the plan. Pro has none. Each tool step is one more request, so connectors use up the limit faster.

So every connector is code on the phone (Swift and Kotlin) that ChatGPT calls as a tool. The phone talks to the service directly, signed in as the person. Rule that comes with it: the repo is public, so we can never put a secret key in the app. A service that needs a "client secret" to sign people in needs a server, or a trick.

## 1. Free, and no server of ours

| Connector | iPhone | Android | Notes |
|---|---|---|---|
| **Web search** (news, scores, opening hours, facts) | ✓ | ✓ | OpenAI's `web_search`, paid by the plan. Covers many "connectors" on its own. |
| **Calendar** | ✓ EventKit | ✓ Calendar provider | Sees every account the phone has (iCloud, Google, Exchange). |
| **Reminders and to-dos** | ✓ EventKit | Google Tasks API | Android has no shared reminders app. Google Tasks is free and signs in from the phone. |
| **Contacts** | ✓ | ✓ | Needed for "call mum" and "message Sara". |
| **Location, "where am I"** | ✓ | ✓ | GPS on the phone. |
| **Places and directions** | ✓ MapKit search and directions, free with no key | Partly | Android has free address lookup only. For shops and routes see group 2. |
| **Weather** | ✓ [WeatherKit](https://developer.apple.com/weatherkit/get-started/) | Web search | WeatherKit includes 500,000 calls a month with the $99 Apple developer membership, which the App Store needs anyway. |
| **Alarms and timers** | ✓ [AlarmKit](https://www.macrumors.com/2025/06/11/ios-26-third-party-alarm-apps/), iOS 26+ | ✓ Alarm clock intent | Real system alarms that ring when locked. |
| **Phone calls** | Group 3 | ✓ Call permission | Android can place the call itself. |
| **Music you already play** | Glasses buttons | ✓ Media controls | Pause, skip, volume. On Android through notification access, on both through the glasses' Bluetooth headset buttons. |
| **Apple Music** | ✓ MusicKit | ✗ | "Play my workout playlist." Needs the person's Apple Music plan. |
| **Health** (steps, sleep, heart rate) | ✓ HealthKit | ✓ Health Connect | Read only to start. |
| **Smart home** | ✓ HomeKit | [Google Home APIs](https://developers.home.google.com/apis) | Google's are in beta and need certification before launch. Philips Hue and Home Assistant work over home Wi-Fi with no account. |
| **Photos on the phone** | ✓ | ✓ | "Send the last photo to Sara." |
| **Telegram** | ✓ | ✓ | Done, see [telegram-connector.md](telegram-connector.md). |
| **Outlook, Hotmail, Microsoft 365**: mail, calendar, To Do, OneDrive | ✓ | ✓ | Microsoft Graph signs in from the phone with no secret and is free. Publisher verification is free. |
| **Google Calendar and Tasks** (when not added to the phone) | ✓ | ✓ | Free. These are "sensitive" permissions: Google checks the app once, at no cost. |
| **Send Gmail** (`gmail.send`) | ✓ | ✓ | Also only "sensitive", so free. Reading Gmail is in group 2. |
| **Slack** | ✓ | ✓ | Slack [added phone sign-in without a secret (PKCE)](https://docs.slack.dev/authentication/using-pkce) for public apps. Some company workspaces block outside apps. |
| **Notion** | ✓ | ✓ | Notion's normal sign-in needs a secret, but its official MCP server lets [any app register itself](https://developers.notion.com/guides/mcp/build-mcp-client) and sign in from the phone. The phone speaks MCP to Notion and passes the tools on to ChatGPT. To test: Notion may refuse our app's return address. |
| **Linear** and other services with an open MCP server | ✓ | ✓ | Same idea as Notion. Check each service: [Asana's](https://developers.asana.com/docs/integrating-with-asanas-mcp-server) and Slack's MCP servers need a secret. |
| **Dropbox, GitHub** | ✓ | ✓ | Both sign in from the phone, free. |

## 2. Possible, but it costs money

| Connector | What it costs | Cheaper way |
|---|---|---|
| **Read Gmail** (inbox, search, summaries) | Google treats it as a "restricted" permission. Before a public launch the app needs a yearly [security assessment](https://support.google.com/cloud/answer/13465431), reported at a few thousand dollars or more. Sending email bodies to OpenAI probably counts as sending them to a server. | Up to 100 named testers can use an unchecked app, enough for the prototype. Gmail already shows up in the phone's notifications, so new mail can come from there (group 3). |
| **Full Google Drive search** | Same restricted permission and assessment. | Only files the app creates or the person picks (`drive.file`) are free. |
| **Places and directions on Android** | [Google Places and Routes](https://developers.google.com/maps/billing-and-pricing/pricing): 5,000 to 10,000 free calls a month for the whole app, then per call. | Web search for "nearest pharmacy", then open Google Maps to drive there. |
| **Weather on Android at launch** | [Open-Meteo](https://open-meteo.com/en/terms) is free only for non-commercial use, under 10,000 calls a day. A paid plan for a product. | Web search, or WeatherKit through a small server. |
| **YouTube** | The API is free, but the 10,000 daily units are shared by every user of our app, and one search uses 100. A higher limit needs Google's review. | Web search, then open the video in YouTube. |
| **Photo editing** | Paid per image through an API key. Already in the blueprint. | — |
| **Spotify** | Since [February 2026](https://developer.spotify.com/blog/2026-02-06-update-on-developer-access-and-platform-security), a test app allows only 5 users and its owner needs Premium. More users needs Spotify's approval, aimed at large companies. | See group 3. |
| **Alerts while the app sleeps** ("tell me when Sara emails") | Gmail, Slack and others announce new items only to a server. A small server is cheap, but we said no server. | Read the phone's notifications instead (Android, and the glasses on iPhone, group 3). |
| **WhatsApp Business API** | Per message, from our number, not the person's. | Not useful. See [whatsapp-research.md](whatsapp-research.md). |

## 3. Not possible the normal way, so we need a trick

These services have no allowed API for what we want. Three tricks come back again and again:

- **Hand off to Siri or Gemini.** The glasses act as a normal Bluetooth headset and start the phone's own assistant, like AirPods do. Siri and Gemini can use apps we can't, even when locked. The person hears Siri, not our assistant, for that request.
- **Phone notifications.** On Android our app can read notifications and answer through their reply button. On iPhone our app can't, but the glasses can: Apple lets a Bluetooth accessory receive the phone's notifications ([ANCS](https://developer.apple.com/library/archive/documentation/CoreBluetooth/Reference/AppleNotificationCenterServiceSpecification/Specification/Specification.html)), the way smartwatches do. The glasses forward them to our app. On iPhone this can read, but not reply.
- **Open the app with everything filled in.** A link opens the other app ready to go, and the person taps the last button. It needs the phone in hand, so it is the fallback.

| Connector | Why it isn't possible | Trick |
|---|---|---|
| **WhatsApp** | No API for personal accounts. Unofficial ones get accounts banned. | Siri or Gemini to message anyone; on Android, read and reply to new messages through notifications. Details in [whatsapp-research.md](whatsapp-research.md). |
| **iMessage and SMS** | iPhone has no API. On Android, Google Play only lets the [default SMS app](https://support.google.com/googleplay/android-developer/answer/10208820) send SMS. | Siri or Gemini. Reading new messages through notifications (glasses on iPhone, app on Android); replying on Android. |
| **Instagram, Messenger, Signal, Snapchat, LinkedIn, Discord messages** | No API for personal messages. | Same as SMS: notifications, plus Siri or Gemini where they support the app. |
| **Phone calls on iPhone** | Apps can't place a call in the background. | The glasses dial: a Bluetooth headset can ask the phone to call a number, the way car kits do. [Reports say](https://lists.apple.com/archives/bluetooth-dev/2015/Dec/msg00013.html) iPhones accept it from car kits but have refused some homemade devices, so it must be tested on our board. Siri as a fallback. |
| **Spotify** ("play Drake") | API closed to small apps (group 2). | Pause and skip work everywhere through the glasses' buttons. "Play X": on Android, ask the playing app through media controls ("play from search"), to test with Spotify; on iPhone, hand off to Siri. |
| **Reading new email from Gmail, iCloud and others** | Reading Gmail costs money; iCloud Mail has no API. | Notifications: the mail app's notification already holds the sender and the start of the message. |
| **iCloud Mail, iCloud Calendar on Android** | No API, only the old mail and calendar protocols. | The person makes an app-specific password at appleid.apple.com and the app uses those protocols. Works, but asks a lot of the person. |
| **Apple Notes, Google Keep** | No API (Keep's is for companies only). | Siri for Apple Notes. Offer Notion, Google Tasks or notes kept in our own app instead. |
| **Uber, Bolt, Careem** | The ride API is for partners only. | Open the app with pickup and drop-off filled in ([Uber's links](https://developer.uber.com/docs/deep-linking)); the person confirms. On iPhone, Siri can book through apps that support it. |
| **Food delivery and shopping** (Talabat, Uber Eats, Amazon) | No ordering API for outside apps. | Web search to compare, then open the app on the right page. |
| **Banking and payments** | Not open to us, and risky. | Leave out. Siri or Gemini if a bank supports it. |

## Recommendation

1. **Start with what is already on the phone:** web search, calendar, reminders, contacts, location, alarms, weather on iPhone, media controls. No sign-in screen, free, and most of the daily questions.
2. **Then the services with phone sign-in:** Microsoft (Outlook and To Do), Google Calendar and Tasks, sending Gmail, Slack. One sign-in each in Settings › Connectors, like Telegram.
3. **Build notifications early.** One piece (Android notification access, ANCS on the glasses for iPhone) covers new messages from WhatsApp, SMS, Gmail, Instagram and everything else. Lukas's side needs ANCS in the firmware.
4. **Test the Siri and Gemini handoff** as the answer for "message anyone" and "call anyone" on iPhone, together with the glasses dialing a number.
5. **Try one MCP service (Notion)** to learn whether the phone can talk to official MCP servers. If it can, many more services follow with little work.
6. **Leave the paid ones until launch.** Reading Gmail and full Drive work for 100 testers without the assessment.

## Still to test

- Web search through the plan, on a real Plus and Pro account.
- Notion's MCP sign-in from the phone, with our app's return address.
- The glasses asking an iPhone to dial a number, on the real board.
- "Play from search" on Android with Spotify and YouTube Music.
- ANCS on the ESP32-S31.
