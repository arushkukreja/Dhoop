<div align="center">

<img src="docs/icon.png" width="120" alt="OpenBand app icon" />

# OpenBand

**A private, local-first iPhone app for a WHOOP strap you own.**
Live heart rate, HRV, sleep, readiness and effort. No account, no cloud, no subscription.

![Platform](https://img.shields.io/badge/platform-iOS%2017%2B-0b0d10?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20SwiftData-40e0d0?logo=swift&logoColor=white)
![Bluetooth](https://img.shields.io/badge/Core%20Bluetooth-BLE-0b0d10)
![Privacy](https://img.shields.io/badge/data-stays%20on%20device-40e0d0)

*Unofficial. Not affiliated with or endorsed by WHOOP.*

</div>

---

## Why I built it

A WHOOP strap is a good sensor, but on newer firmware (**50.43.x** on the WHOOP 5.0) the data stored on the strap is reportedly locked unless you hold an active, WHOOP-signed membership. The hardware is yours. The numbers it measures are not available to you without a subscription.

I wanted to find out how much of the WHOOP experience could be rebuilt from what the strap still broadcasts openly, using only a phone and no server. The answer turned out to be most of it:

- **Own the data.** Everything is stored on the phone. Nothing is uploaded and there is no account. You can export every minute and every beat interval as CSV.
- **Understand the numbers.** Each metric is computed by code you can read, and an in-app FAQ explains how. Nothing is a black box.
- **Work with locked firmware.** Instead of fighting the lock, the app reads the *live* stream and builds its own history from it.

It is also an engineering project I enjoyed: a reverse-engineered Bluetooth protocol, signal processing on noisy sensor data, and a polished SwiftUI interface, all in one app.

## What it does

| Tab | What you get |
|---|---|
| **Today** | Readiness (1–99), last night's sleep, HRV, resting heart rate, respiratory rate, live stress (0–3), a scrubbable heart-rate chart for the day, Effort (0–21) with a target range, time in each heart-rate zone, auto-detected workouts and marked moments |
| **Trends** | Any metric over time with a shaded "normal range" (mean ± 1 SD), drag-to-read any day, and a plain-language comparison with the previous period |
| **Journal** | Your own yes/no questions each day. The app shows how each answer lines up with the next morning's Readiness, once there are enough days to compare |
| **Band** | Connect or disconnect, strap battery and firmware, motion-sensor and double-tap settings, wake alarm, heart-rate settings, history import, CSV export, FAQ and diagnostics |

### Feature highlights

**Live recording**
- Streams heart rate, beat-to-beat (R-R) intervals, orientation and ~100 Hz accelerometer and gyro data from the strap.
- Aggregates it into one-minute samples stored locally with SwiftData.
- Reconnects by itself after drops and app relaunches. Bluetooth background mode and iOS state restoration let it keep recording with the app closed.
- Falls back to the standard Bluetooth Heart Rate service if the WHOOP-specific stream goes quiet.

**Sleep**
- Detected from motion plus heart rate, with each minute classed as *Still*, *Restless* or *Awake*.
- Reports duration, efficiency, disturbances, consistency, sleep need and sleep debt.
- Any night's bed and wake times can be corrected by hand.
- A **wake alarm** is stored on the strap itself and vibrates it, so it works even with the phone asleep or out of range.

**Recovery and effort**
- **Readiness** compares overnight HRV, resting HR, respiratory rate and sleep performance with your own previous 30 nights, with HRV weighted most.
- **Effort** is a 0–21 logarithmic strain score computed from time in heart-rate zones.
- **Workouts** are found automatically from sustained stretches of raised heart rate, so you never press start.
- **Stress** comes from heart rate above resting and HRV below your overnight level, while you are still.

**Double-tap marks**
- Double-tap the strap to drop a timestamped mark, for example when you have a coffee, and label it later.

**Bring your history**
- Import a **WHOOP data export** (cycles, sleeps, workouts, journal) or **Apple Health** sleep, resting HR and breathing rate.
- Imports only fill empty days and never overwrite data the app recorded itself.
- Drop export files into the app's Files folder and they are picked up automatically.

## How it works

```
 WHOOP strap ──BLE──▶ WhoopBLE package ──▶ BandManager ──▶ MinuteSample (SwiftData)
  HR · R-R · IMU      frame parsing,        owns the           1 row / minute
  alarm · battery     CRC, handshake        connection              │
                                                                    ▼
                          SwiftUI views ◀── DaySummary ◀── Analysis (pure functions)
                      Today · Trends · Journal · Band     sleep · readiness · effort
```

- **`Packages/WhoopBLE`** is the Bluetooth layer: it parses frames, checks CRCs and handles the connection handshake. It is a vendored copy of [WhoopBLE](https://github.com/Asherlc/whoop-ble-swift) (MIT), with the Expo bridge removed and one addition: the WHOOP 5.0 `GET_HELLO` command, which reads firmware and battery.
- **`Band/BandManager.swift`** owns the connection and every live stream, and turns raw beats into one-minute samples.
- **`Band/Analysis.swift`** is a set of pure functions that turn stored minutes into sleep, readiness, effort, zones, workouts and stress. Pure functions keep the maths easy to read and test.
- **`Band/HRVMath.swift`** cleans R-R intervals (it drops physiologically implausible values and artifacts) and computes RMSSD and SDNN.
- **`Models/`** holds the SwiftData models. `DaySummary` caches finished days so Trends doesn't rescan every minute.
- **`Views/`** is SwiftUI throughout, in an always-dark, teal-on-graphite design.

### Some of the interesting problems

- **Measuring HRV from a wrist sensor.** Raw beat intervals contain missed and spurious beats. Each interval is checked against the median of its neighbours (±25%) before RMSSD is computed. Overnight HRV uses the calmest still minutes late in the night, averaged on a log scale.
- **Sleep without brain waves.** The strap can't see sleep stages, so the app looks for the longest run of low-movement, near-lowest-heart-rate minutes, bridges short awake gaps and requires a sustained still stretch at both ends.
- **Breathing rate from heartbeats.** Heart rate rises on each in-breath, so the app detrends the R-R series and counts peaks to get breaths per minute.
- **Personal baselines.** Readiness is a z-score against your own history, not a population average, and stays empty until there are enough nights to be meaningful.
- **Recording in the background.** Bluetooth restoration, automatic reconnect and a watchdog for "connected but silent" straps keep the data continuous.

## Run it

**Requirements:** a Mac with Xcode, an iPhone on iOS 17+ and a WHOOP strap you own.

1. Plug in your iPhone, unlock it and tap **Trust**.
2. Turn on **Settings → Privacy & Security → Developer Mode** and restart if asked.
3. Open `OpenBand.xcodeproj` in Xcode.
4. In **Signing & Capabilities**, pick your **Team** (a free personal team works). If the bundle ID is taken, change `local.openband.app` to something unique.
5. Select your iPhone and press **Run** (⌘R). On first launch, trust the developer under **Settings → General → VPN & Device Management**.
6. **Close or delete the official WHOOP app.** The strap talks to one app at a time.
7. Open the app, tap **Connect** and accept the Bluetooth prompts.

**No strap?** Tap **Try demo data** to feed synthetic beats, or launch a Debug build with the `-demoHistory` argument to load three weeks of generated history so every screen has content.

> With a free Apple ID the app stops opening after 7 days. Re-run it from Xcode to renew.

## Limitations

I'd rather be upfront about what this is and isn't:

- **It only records while connected.** If the phone is out of range or iOS suspends the app, those minutes are lost. This is the cost of not using the locked stored history.
- **Every number is an estimate.** The formulas are my own. They are not validated against WHOOP or clinical devices, so scores won't match WHOOP's. This is not medical advice.
- **Sleep is not staged.** It reports Still, Restless and Awake, not lab-style Deep and REM.
- **It depends on a reverse-engineered protocol.** A firmware update could break it without warning.
- **One strap, one phone, no sync.** Use the CSV export to back up your data.

## Tech

Swift · SwiftUI · SwiftData · Core Bluetooth · Swift Charts · HealthKit · custom BLE frame parsing with CRC · signal processing (RMSSD, SDNN, artifact filtering, respiratory sinus arrhythmia)

## Credits

- Bluetooth layer: [WhoopBLE](https://github.com/Asherlc/whoop-ble-swift) by Asher Cohen (MIT licence), vendored in `Packages/WhoopBLE`.
- WHOOP 5.0 `GET_HELLO` protocol notes: [NOOP](https://github.com/ryanbr/noop/blob/main/docs/PROTOCOL_TRANSPORT.md).

OpenBand is an independent project. WHOOP is a trademark of its respective owner.
