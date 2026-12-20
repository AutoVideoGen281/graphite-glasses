# Start here, Lukas

We are building AI glasses that work with a phone. The glasses listen and speak, and the phone does the AI work. Michel makes the phone apps. You make the code for the board.

## Read these first

1. The AI glasses blueprint: the whole product in five pages. It isn't public, so Michel sends you the PDF. It is the plan, so where it differs from the code or your board, tell us and we'll update it. Please don't add it to this project.
2. [How the phone and the glasses talk](protocol/BLUETOOTH.md): every Bluetooth message, the rules when something goes wrong, and the speeds we measured. The board has to follow this page.
3. [README](README.md): what is in each folder and how to run it.

## Where we are

- The iPhone and Android apps connect over real Bluetooth and play a recorded reply, also with the phone locked.
- We tested them with "pretend glasses", a Mac program that acts as the glasses. No real board has been tested.
- There is no AI, camera or wake word yet.

We kept your phone kit, revision 1.2.1, unchanged in `lukas-kit`. The iPhone app and the Mac program use its message and sound code. The Bluetooth connection is our own, and the Android app is a new version in Kotlin that produces exactly the same bytes as your kit.

## What we need from you

1. **The board's code**, in `firmware`. Please send the version that matches kit 1.2.1.
2. **The exact board name**, and how the button, microphone and speaker are wired.
3. **Fast replies.** The characteristic the phone writes to (`4fee8402-…`) must allow "write without response" as well as normal writes. On the S25 Ultra this cut the reply from 5.87 to 1.28 seconds.
4. **The voice sent while the person is still talking**, not after they let go of the button. After 8 seconds of talking, sending it all at the end takes 4 to 5 seconds.

Please also answer these, so we can finish the Bluetooth page:

- How do message types 15 and 19 differ?
- Does the sound start before every piece of the reply has arrived?
- Is the board you have an ESP32-S3? The blueprint suggests the ESP32-S31 for the final glasses.

## The first test with a real board

1. Put your code on the board and turn it on.
2. Open Graphite on a phone and pick the board.
3. Hold the button, say something, and let go. The glasses should say "Graphite is ready".
4. Do it again with the phone locked.
5. Turn the board off during a reply. The phone should notice. After you connect again, nothing old should play.

Then we measure 30 presses in a row with the phone locked. Your goal from the kit stays the same: all 30 are heard, and p95 is under 4 seconds.

## When you want to change something

If a change affects what the phone and the glasses send each other, change `protocol/BLUETOOTH.md` first and tell Michel. Then we change both sides.
