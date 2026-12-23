# How the phone and the glasses talk

Both sides follow this page. If one side needs a change, change this page first, then the code.

The A8 voice bench uses the revision 1.2.1 codec. The packet layout and UUIDs are unchanged. These are source-level rules. Radio and speaker behavior still need a board test.

## Connection

The glasses advertise one Bluetooth LE service. The phone connects to it.

| What | UUID |
|---|---|
| Service | `4fee8400-0622-4841-8d74-58a84ad9ed12` |
| Glasses to phone (notify) | `4fee8401-0622-4841-8d74-58a84ad9ed12` |
| Phone to glasses (write, and write without response) | `4fee8402-0622-4841-8d74-58a84ad9ed12` |

Every message is exactly 97 bytes, so the link must carry at least 97 bytes at once. On Android, ask for a bigger MTU first.

## One message

Numbers are little-endian.

| Bytes | Meaning |
|---|---|
| 0 | Always 4 |
| 1 | Message type, below |
| 2 to 5 | Turn number. Advances for each recording, skips 0 and wraps after 0xffffffff |
| 6 to 7 | `k`, the piece number |
| 8 to 9 | `n`, the total |
| 10 to 92 | Content, 83 bytes, zero filled |
| 93 to 96 | CRC-32 of bytes 0 to 92 |

## Message types

| Type | From | Meaning |
|---|---|---|
| 1 | Glasses | One piece of the wearer's voice. `k` is the piece, `n` is 0, at most 30,000 pieces (5 minutes) |
| 2 | Glasses | One piece of a photo. Not used yet |
| 3 | Phone | One piece of the spoken reply, `k` of `n`. In an open reply, `n` is 0 |
| 10 | Glasses | "That was everything." `k` is the number of voice pieces, `n` the photo size in bytes, or 0 |
| 11 | Phone | "Voice piece `k` is missing, send it again." Also while the wearer is still talking |
| 12 | Phone | "Photo piece `k` is missing, send it again" |
| 13 | Phone | "I have everything" |
| 14 | Glasses | "Ready for the reply." Repeated until the first piece arrives. Content bit 0 set: "I can take an open reply". Bit 1 set as well: "and one of up to 60 seconds" |
| 15, 19 | Glasses | "These reply pieces are missing." `n` is the total, or 0 while an open reply has no total yet. If the first content bit is 0, only piece `k` is missing. Otherwise bit `i` means piece `k + i` is missing. Type 19 requests gaps below the highest received piece while data is arriving. Type 15 requests any remaining gaps, including the tail, after a lull |
| 17 | Glasses | "I finished playing" |
| 18 | Either | "Cancel this turn" |
| 20 | Phone | "The open reply has `n` pieces." Only in an open reply, after its last piece |

## Sound

16,000 samples a second, one channel. Each piece holds 160 samples (10 ms) as IMA ADPCM: first sample (2 bytes), step index (1 byte), then 159 four-bit codes, low half first. Each piece can be decoded alone.

`test-frames.bin` is the "Graphite is ready" clip as turn 22: 166 messages of 97 bytes, made by the Swift code. Any new implementation must produce exactly the same bytes.

## One turn

1. The wearer holds the button. The A8 firmware debounces the press, waits for a hold and discards the first eight microphone blocks.
2. The board streams type 1 while held, then sends type 10 on release or at the 30,000-block cap (5 minutes). The pretend glasses on the Mac do the same. Short recordings below 15 blocks are canceled.
3. The phone asks for anything missing (11), then says it has everything (13).
4. The glasses say they are ready (14).
5. The phone sends the reply (3) and resends missing pieces when asked (15 or 19).
6. The glasses play it and say they are done (17). A8 queues playback on release, without a second tap. Even at the cap it waits for release. It can start with at least 65 contiguous blocks, no known gap and enough estimated buffer for the rest. Shorter answers wait for completion. A missing block pauses further output until repaired. Type 17 marks the end of the firmware playback routine, not a measured acoustic event.

## Open reply

The phone can start sending the reply before it knows how long it is, so the glasses can start speaking while ChatGPT is still writing. Both sides must support it. Glasses that don't, and phones that don't, keep the steps above unchanged.

1. Glasses that can take an open reply set content bit 0 in every type 14. Older glasses send 0 there.
2. The phone then sends pieces as the sound is made: type 3 with `k` counting from 0 and `n` = 0. Each piece is the same IMA ADPCM block as above. Confirm at least every 200th piece (Android confirms every 20th; on an iPhone that costs a fifth of the speed). There can be pauses between pieces while the phone makes more sound.
3. After the last piece the phone sends type 20 with `n` = the number of pieces, confirmed. From then on it is a normal reply of `n` pieces. Pieces sent again keep `n` = 0.
4. While there is no total, type 19 works as above with `n` = 0. After a lull the glasses send type 15 with `n` = 0, `k` = the first piece they don't have, and the gaps below the highest piece they have. The phone sends again any listed piece it has already sent, and type 20 again if the reply has ended. If the first content bit is 0 and `k` hasn't been sent yet, there is nothing to send.
5. The glasses may start playing once they have at least 65 pieces in a row with no gap, and enough of them to cover what a full 60 s reply would still be short of if the rest came 10% slower than these did. When pieces take up to 9 ms each, that is 65 pieces. At 10 ms, as fast as they play, it is about 5.5 s of sound. After type 20 they use the rule in step 6 of One turn. If playback reaches a piece that hasn't arrived, it pauses until it has 40 pieces (0.4 s) in a row ahead, or the whole reply.
6. The glasses ignore type 20 when `n` is 0, above their longest reply, or not above the highest piece they already have, and ignore pieces with `n` > 0 in an open reply.

## How long a turn can be

| | Longest | Older boards (revision 1.2.1, or before 23 December 2026) |
|---|---|---|
| Voice | 30,000 pieces, 5 minutes | 800 pieces, 8 s |
| Open reply | 6000 pieces, 60 s | 1200 pieces, 12 s |
| Reply with its total in every piece | 1200 pieces, 12 s | 1200 pieces, 12 s |

- The phone sends more than 1200 pieces only when content bits 0 and 1 are both set in type 14. So older boards keep working with a newer phone.
- The glasses can't know how much voice the phone takes. A board with the 5 minute limit needs an app from 23 December 2026 or later: an older app never accepts a question longer than 8 s.
- **Repairs while talking.** Voice pieces arrive in order, so a gap below the newest piece is a lost piece. The phone asks for it with type 11 straight away, one gap at a time, and again if it hasn't come 25 pieces later. The glasses send it between two new pieces. A board that ignores type 11 while recording still works: the phone asks again after type 10.
- After type 10 the phone answers each repaired piece with the next type 11, or with type 13 when nothing is missing, without waiting for another type 10.
- The glasses keep the whole question in memory until the phone has it: 30,000 pieces of 83 bytes is 2.5 MB. The answer uses the same memory after that.
- Timeouts count from the last progress, not from the start of the turn. The glasses give up after 90 s without the first reply piece, or 30 s without a new piece or a played one after that. Recording ends by itself at the cap. After type 10 the glasses give up 30 s after the last new voice piece was asked for. The phone gives up 180 s after the first sound was made.

## Rules when something goes wrong

- The phone sends one message at a time.
- The phone requests write responses for control and repair writes. On the fast path, sequential type 3 writes request a response only for every twentieth piece and the final piece. Board notifications are unacknowledged. The A8 write characteristic advertises both modes. Confirm support on real hardware before relying on the fast path.
- If the connection drops, that turn is over. An old reply never plays later. Only a new press starts a new turn.
- If a message isn't confirmed within 3 seconds, the phone disconnects and waits for the person to connect again.
- A local cancellation, short recording, device error or timeout after the first audio notification should send type 18 when the link is usable. An incoming cancel is not echoed.
- A newer valid voice block or voice-only end marker supersedes an unfinished turn on the same connection. This recovers when the final 17 or 18 notification was lost. Clear old queued data but keep any outstanding write slot occupied until its callback drains. Compare IDs modulo 2^32 with a forward distance strictly below 2^31. Never revive an equal or older ended turn.
- An additional debounced press during upload, reply download or playback cancels. After cancel the user must release and press again to begin a fresh turn.

## Measured speed

Galaxy S25 Ultra, iPhone 15 Pro Max and the pretend glasses on a Mac, 2026-12-20. Time from releasing the button to having the whole 1.66 second reply, after a 0.5 second press, 30 presses each.

| Phone | How reply pieces are sent | Middle | p95 | Slowest |
|---|---|---|---|---|
| S25 Ultra | Every piece confirmed | 5.87 s | 6.02 s | 6.04 s |
| S25 Ultra | Every 20th confirmed | 1.28 s | 1.62 s | 1.78 s |
| S25 Ultra | Every 20th confirmed, phone locked | 1.31 s | 1.37 s | 1.43 s |
| iPhone 15 Pro Max | First version, meant to confirm every 20th | 5.87 s | 6.81 s | 7.42 s |
| iPhone 15 Pro Max | Every 20th confirmed | 2.14 s | 2.36 s | 2.39 s |
| iPhone 15 Pro Max | Every 20th confirmed, phone locked | 2.24 s | 3.04 s | 3.08 s |

The first iPhone version sent a confirmed message whenever `canSendWriteWithoutResponse` was false. Now it sends the piece anyway and waits up to 0.1 s for `peripheralIsReady`.

On that day the pretend glasses still sent the voice after the button was released, which took 1.4 s (iPhone 1.9 s) for 3 seconds of voice and 3.7 s (iPhone 5.0 s) for 8 seconds. Since 22 December they send it while the person is still talking, like the real board.

These times leave out the AI, the speaker and the real board.

## Difference from lukas-kit

The test code in `lukas-kit` confirms every piece and asks a person to restart the glasses before the first connection. Our apps do neither. When something goes wrong, they close the connection completely and wait for the person to connect again.
