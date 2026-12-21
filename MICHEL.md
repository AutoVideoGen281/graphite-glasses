# Graphite Lab • Michel and AI assistant handoff

[Download Graphite-Lab-Mac.zip](https://github.com/AutoVideoGen281/graphite-glasses/raw/refs/heads/graphite-lab-mac/Graphite-Lab-Mac.zip) · Apple silicon Mac, macOS 14+ · iPhone or Android with Graphite installed

## Michel — first run

1. Unzip on the Mac, close other glasses simulators and open Graphite Lab.app. If macOS blocks the development build, use the local build below. Keep system security settings enabled.
2. Choose **iPhone** or **Android** on the Mac. Allow Bluetooth. Open Graphite on just that phone and connect to Graphite or the Mac name inside the app. Wait for **Phone connected**. Local mode never uses a phone.
3. Select **Foreground → Start test**. Expect one “Graphite is ready” recording and **166 frames / Complete**. If it fails, export the CSV and troubleshoot before proceeding.
4. Run **Background** and switch to another app without force-quitting Graphite. Then run **Locked** and lock the phone within 15 seconds. Leave it locked through 30 attempts, Mac awake and lid open. Stop at first failure and keep the evidence. Do not inadvertently unlock with Face ID.
5. For a separate inactivity check, lock the phone first and run **30 min locked**. It sends one probe after 30 minutes. **Packet loss** tests recovery from three dropped voice packets and four dropped reply packets.
6. Export CSV before quitting. Report phone model, OS, installed build, power-saving mode, observed lock interval, missed or duplicate sounds, and any disconnect. Switch to Local to stop advertising. Repeat with the other phone separately.

## AI assistant — setup and assessment

Use the self-contained source inside the ZIP. This branch distributes a snapshot. The other repository files may be older. The Mac runs the A8 C++ sketch with simulated peripherals, a synthetic one-second button test and real CoreBluetooth when a phone is selected. The phone must implement the A8 voice link, protocol 1.2.1, with the bundled test reply. No PCB, phone cable, microphone recording, account login or API key needed. Only use synthetic data on this unauthenticated bench.

If helping Michel, check the Mac architecture and installed Graphite version first. Never report a physical pass from an offline run. Ask Michel to operate the phone and confirm lock state. Do not modify the phone app or upload logs unless asked.

### Rebuild if needed

In Terminal, change directory to the extracted Graphite-Lab/source folder. Requires Apple command line developer tools. Quit any running copy before building.

```sh
bash simulator/Lab/build.sh
open "simulator/build/Graphite Lab.app"
```

The build runs offline checks automatically. To analyze a real exported session from the same source directory, replace the example path below.

```sh
python3 simulator/Lab/score.py "/path/to/Graphite-trials.csv"
```

- Inspect simulator/Lab/README.md, Session.swift, Sketch.cpp and simulator/Sources/GlassesRadio.swift for the test path. The host Swift peer lives in app/modules/graphite/ios/Link/PhoneLink.swift. The Android peer is in the shared repo.
- Verify BLE service 4fee8400-0622-4841-8d74-58a84ad9ed12, notify 4fee8401 and write 4fee8402 with the same suffix. Minimum payload 97 bytes. If discovery fails, check permissions, competing phones and simulator power. If replies fail, check protocol and fixture compatibility.
- Report completed trials out of 30, failures, unique turn IDs, repairs and p95 virtual I²S time. A complete locked series requires 30 distinct valid turns. Flag p95 at or above 4 seconds. The Mac cannot independently attest lock state. Device labels are manual.
- Virtual I²S is the first firmware output block. Mac audio plays after full verification. Neither proves real acoustic latency, live ChatGPT, camera operation or physical ESP32 performance.

