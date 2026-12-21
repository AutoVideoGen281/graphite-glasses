# Graphite • Team handoff for Michel and Lukas
**21 December 2026 · Lebanon · Engineering and sourcing review**

**Decision — run the current phone tests now. Hold purchases and PCB fabrication.** The team has demonstrated a recorded reply on locked phones with a Mac acting as the glasses. We still need to prove the complete experience with live AI, real microphones, open-ear speakers and a wearable power supply.

**Michel’s next step** is to [open Graphite Lab and run the phone checks](https://github.com/AutoVideoGen281/graphite-glasses/blob/graphite-lab-mac/MICHEL.md). No electronics purchase or app rewrite is needed to try the fixture with a compatible build.

## Confirmed and pending

| Area | Evidence we have | Still awaiting |
|---|---|---|
| App | Pairing and text chat exist. [PR #2](https://github.com/AutoVideoGen281/graphite-glasses/pull/2) added connector and chat media work. | A live spoken reply to a glasses request, images from the glasses and spoken approval before external actions. |
| Phone locked | The [20 December trial](protocol/BLUETOOTH.md#measured-speed) used real phones and an earlier Mac simulator. Over 30 presses per phone, the 95th percentile time from release to receiving the **whole recording** was 1.37 s on Galaxy S25 Ultra and 3.04 s on iPhone 15 Pro Max. | Repeat on the current builds, including extended idle. The earlier times exclude AI and actual speaker playback. |
| Voice software | [A8 firmware](firmware/README.md) and Swift/Kotlin peers. Two simulated audio profiles completed 120 host turns total. A separate local lab self-test completed 30. | Physical board, live microphone, first-syllable capture and audible response timing. |
| Music | A separate Classic Bluetooth receiver compiled for original ESP32. Digital tests covered 256 configuration bytes and 65,536 stereo sample pairs. | Pairing, playback, left/right separation, acoustics and uninterrupted coexistence with voice on one controller. |
| Circuit | Local C0 schematic has 150 references. A parser reconstructed 509 connections and 41 intentional unconnected pins. Checks caught 17 deliberately introduced faults. | Native KiCad electrical checks, independent package review, actual layout, routing, antenna tuning, thermal tests and manufacturing checks. |
| Battery and camera | Power studies found insufficient margin on one hinge design. Camera control logic was tested against simulated faults. | Qualified protected pack, measured current and temperature, exact camera revision, focus supply, visible indicator and authenticated image transfer. Keep the camera disconnected. |

The app snapshot is main at a0b3c81. Hardware results refer to Lukas’s local engineering commit 76eafd7. This report does not merge that code into the app. The [Mac lab package](https://github.com/AutoVideoGen281/graphite-glasses/tree/graphite-lab-mac) is a separate snapshot. Use its handoff for testing and keep current app development on main.

## Plans A, B and C

These are engineering choices, separate from the previous project phase names. **Run Plan B’s free tests now while checking Plan A supply.** The product goal remains clear, everyday glasses with the phone doing the heavy AI work.

| Route | What we build | When to proceed or change course |
|---|---|---|
| **A · Preferred integrated glasses** | Evaluate one ESP32-S31 for Bluetooth voice/control, standard phone music and still images. Compare two IM69D128S mics against one, two MAX98357A amplifiers and SP-1308 drivers. Start with push-to-talk. | Require a traceable board and production chip supply, successful firmware port, real music-to-voice handoff on both phones, acceptable sound, frame fit and measured power. A board listing alone is insufficient. |
| **B · Local test setup** | Use the Mac first. Then borrow an ESP32-S3 N16R8 for voice and an original ESP32-WROOM-32 for music. Reuse test equipment between separate runs. | Use while the S31 is unavailable or unproven. If either test fails, isolate app, radio, mic or speaker before combining functions. Two working rigs cannot establish single-chip coexistence. |
| **C · Fallback if integration fails** | If S31 sourcing or coexistence fails, evaluate an S3 plus a dedicated Bluetooth audio module on an external fixture. If power or fit fails, keep the electronics off-head and test an inert frame. | Continue only if a supported audio module, measured sound, battery use, weight and antenna clearance meet the same quality goals. Otherwise retain the voice prototype and reopen the processor or frame choice. No second-radio design is approved. |

## Quality criteria before committing to components

These are proposed acceptance tests. The results are still open.

- **Speech.** Compare identical recordings with one and two mics. Use 20 phrases per language per condition in Lebanese Arabic, French and English, in quiet, traffic and wind. Check first syllables. Keep the pair only if it reduces word errors in noise by at least 10% relatively, with at most two percentage points lost in quiet.
- **Open-ear sound.** Compare the same driver in 0.43, 0.60 and 1.00 cm³ chambers at matched ear-fixture level. Record distortion, bass, leakage at 0.5 m and listening impressions. Check channel identity, clicks and dropouts over 30 minutes per phone. The inexpensive desk speaker tests wiring only.
- **Everyday wear.** Check pressure, balance and hinge movement with inert weights. Measure voltage sag, surface temperature, range and audio continuity in the frame. Keep wake detection off until standby drain and false activations are measured.
- **Camera and privacy.** Verify the exact flex, power rails and focus behavior. Confirm visible indication throughout exposure and fault shutdown. Test real image readability and transfer with a locked phone away from home Wi-Fi. Keep personal speech and photos off the unauthenticated lab service.

### What the battery estimate means

At the same usage pace, the eight-hour target is 50 turns, 10 still photos and 30 minutes of music. The sixteen-hour target doubles those counts. Assuming 5 mA idle, 80 mA music, eight seconds per photo, 68% usable energy, 85% conversion efficiency and a further 15% reserve, the model calls for **205 mAh for eight hours** or **410 mAh for sixteen**. These are nominal capacity estimates. A 250 mAh pack is a candidate for the first target only. No tested pack fits and meets all requirements yet. Keep the bench externally powered.

## Lebanon sourcing

Quote requests sent on 21 December. No replies or confirmed delivery dates at the time of this report. No orders or reservations. Dubai is an optional pickup route.

| Supplier | Awaiting | Fallback |
|---|---|---|
| ElectroSlab | Local stock, module markings, headers, amplifier version and delivered quote to Keserwan | Borrow first or check [SparkLab S3](https://sparklablb.com/product-esp32-s3-n16r8-1124) and [original ESP32](https://sparklablb.com/product-esp32-80). |
| Lab404 | S31 board separately from bare silicon, mic carriers and speaker samples | Continue Plan B. Compare the PUI AS01208MS-SP12-WP-LW100-R with its own adapter if the SP-1308 is unavailable. |
| Grepow | Small sample quantities, finished dimensions, protection, temperature sensing, allowable pulses and documented shipment to Lebanon | Keep the emulator and inert fit study. Revisit frame geometry before accepting a larger pack. |

**Alternative bench totals** from listings, assuming one domestic delivery, are $30 for voice, $39 including the second controller with a shared mono amplifier, or $44 with two amplifiers and two speakers. A separate second shipment could add $5. Excludes missing tools, cables, regulated power, dummy loads and assembly. These are estimates for experiments. There is no confirmed cost for finished glasses.

## Michel’s test sequence

1. Use one phone at a time and a compatible [protocol 1.2.1](protocol/BLUETOOTH.md) build. Run **Foreground** first. Expect 166 frames, Complete and exactly one recorded “Graphite is ready” reply. If it fails, export the CSV before changing anything.
2. Run **Background**. Then start **Locked**, lock within 15 seconds and keep the Mac awake. Record the actual lock interval manually. Run a separate **30 min locked** probe after locking the phone.
3. Run **Packet loss** and disconnect during a reply. Confirm that playback stops, no stale reply appears after reconnect, and a new press succeeds. Repeat separately on the other OS.
4. Report 30/30 completed locked turns and p95 under four seconds to the virtual speaker as the initial transport criterion. Record actual audible delay separately. Preserve failed runs and note any unintended unlocks.
5. Keep the fixed recording as a regression test. Add a separate live-response mode and measure release to first audible syllable. Do not grade generated speech against the fixed recording’s bytes. Coordinate protocol changes before modifying either end.

| Phone and OS | Build and power mode | Locked passes / 30 | Virtual p95 | 30 min probe | Loss and reconnect | Audible misses or duplicates |
|---|---|---|---|---|---|---|
| iPhone | Pending | — | — | — | — | — |
| Android | Pending | — | — | — | — | — |

**Lukas** owns supplier follow-up, the S31 port, bench measurements and electrical review. **Michel** owns the current phone runs and live-response mode. **Both** review the logs, sound comparisons and actual delivered costs before any purchase decision.
