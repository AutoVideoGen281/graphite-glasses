# How the phone and the glasses talk

Both sides follow this page. If one side needs a change, change this page first, then the code.

It is written from the phone code in `lukas-kit` (revision 1.2.1). Lines marked **to confirm** are not visible in that code, so Lukas should check them against the firmware.

## Connection

The glasses advertise one Bluetooth LE service. The phone connects to it.

| What | UUID |
|---|---|
| Service | `4fee8400-0622-4841-8d74-58a84ad9ed12` |
| Glasses to phone (notify) | `4fee8401-0622-4841-8d74-58a84ad9ed12` |
| Phone to glasses (write, with a reply) | `4fee8402-0622-4841-8d74-58a84ad9ed12` |

Every message is exactly 97 bytes, so the link must carry at least 97 bytes at once. On Android, ask for a bigger MTU first.

## One message

Numbers are little-endian.

| Bytes | Meaning |
|---|---|
| 0 | Always 4 |
| 1 | Message type, below |
| 2 to 5 | Turn number. Goes up by one for each press, never 0 |
| 6 to 7 | `k`, the piece number |
| 8 to 9 | `n`, the total |
| 10 to 92 | Content, 83 bytes, zero filled |
| 93 to 96 | CRC-32 of bytes 0 to 92 |

## Message types

| Type | From | Meaning |
|---|---|---|
| 1 | Glasses | One piece of the wearer's voice. `k` is the piece, `n` is 0, at most 800 pieces |
| 2 | Glasses | One piece of a photo. Not used yet |
| 3 | Phone | One piece of the spoken reply, `k` of `n` |
| 10 | Glasses | "That was everything." `k` is the number of voice pieces, `n` the photo size in bytes, or 0 |
| 11 | Phone | "Voice piece `k` is missing, send it again" |
| 12 | Phone | "Photo piece `k` is missing, send it again" |
| 13 | Phone | "I have everything" |
| 14 | Glasses | "Ready for the reply." Repeated until the first piece arrives |
| 15, 19 | Glasses | "These reply pieces are missing." `n` is the total. If the first content bit is 0, only piece `k` is missing. Otherwise bit `i` means piece `k + i` is missing. **To confirm:** how 15 and 19 differ |
| 17 | Glasses | "I finished playing" |
| 18 | Either | "Cancel this turn" |

## Sound

16,000 samples a second, one channel. Each piece holds 160 samples (10 ms) as IMA ADPCM: first sample (2 bytes), step index (1 byte), then 159 four-bit codes, low half first. Each piece can be decoded alone.

`test-frames.bin` is the "Graphite is ready" clip as turn 22: 166 messages of 97 bytes, made by the Swift code. Any new implementation must produce exactly the same bytes.

## One turn

1. The wearer holds and releases the button.
2. The glasses send the voice (type 1), then type 10.
3. The phone asks for anything missing (11), then says it has everything (13).
4. The glasses say they are ready (14).
5. The phone sends the reply (3) and resends missing pieces when asked (15 or 19).
6. The glasses play it and say they are done (17). **To confirm:** whether playing starts before every piece has arrived.

## Rules when something goes wrong

- The phone sends one message at a time and waits for Bluetooth to confirm it.
- If the connection drops, that turn is over. An old reply never plays later. Only a new press starts a new turn.
- If a message isn't confirmed within 3 seconds, the phone disconnects and waits for the person to connect again.
- Messages from a turn that has ended are ignored.

The iPhone test code also asks you to confirm that the glasses were just restarted before it connects for the first time, and again after an unconfirmed message. The Android app doesn't ask. It closes the connection completely instead.
