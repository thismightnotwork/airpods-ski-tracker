# AirPods Ski Tracker

iOS + watchOS app that mounts one AirPod on each ski boot and uses the AirPods' built-in IMU (`CMHeadphoneMotionManager`) to track per-boot metrics: edge angle, turns, g-force, turn-to-turn symmetry, early edging.

v1 = record & review (no real-time coaching).

## Screens
- **Record** — live 3D view of both boots from behind the skier, per-boot edge angle cards, turns/speed/max edge/vertical, and a pinned **Stop & Save** control.
- **History** — season totals, run cards, and per-run detail with an edge-angle chart and turn list.
- **Settings** — calibration status/reset, AirPods setup steps, and a diagnostics link (sensor validation + raw CSV export).
- **3D Replay** — the GPS track becomes the slope; boots only (no skis), filmed from behind, leaning with the recorded motion.


## Requirements
- macOS with Xcode 15+
- iPhone running iOS 17+ (for SwiftData / @Observable)
- AirPods 4 (or AirPods 3 / AirPods Pro / AirPods Max — motion-capable models)
- Apple Watch (optional, for companion app)

## Setup in Xcode
1. Create a new **iOS App** project (SwiftUI, Swift, SwiftData). Name it `AirPodsSkiTracker`.
2. Add all files under `AirPodsSkiTracker/` to the app target.
3. Replace the generated `Info.plist` with the provided one (or add the keys: `NSMotionUsageDescription`, `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, `UIBackgroundModes` = location).
4. Add a **Watch App** target and add `AirPodsSkiTrackerWatch/` files.
5. Set deployment target iOS 17.0 / watchOS 10.0.
6. Build & run on a physical iPhone (simulator has no AirPods motion).

## Before you ski
1. Pair AirPods 4 to the iPhone.
2. **Turn OFF Automatic Ear Detection**: Settings → Bluetooth → (i) next to AirPods → Automatic Ear Detection → off. Otherwise motion stops when boots leave the ground.
3. Mount one AirPod in a waterproof pouch on each boot strap. Keep the charging case closed while skiing.
4. Grant Motion & Location permissions on first launch.
5. On flat ground, tap **Calibrate & Record** and stand neutral for 3 s to capture the baseline roll per boot.
6. If only one bud streams, drop the silent bud in its case for ~3 s and take it back out to hand the stream over (the Record screen shows a hint).

## Verification
- `Scripts/verify_core.sh` compiles and runs the pure-math tests (metrics, replay math, meshes).
- `.github/workflows/build.yml` typechecks every iOS and watchOS source, runs the core tests, then builds both targets with XcodeGen + Xcode.
- Codemagic runs the same XcodeGen + unsigned device build and publishes an IPA under `artifacts/`.

## Build with xtool (Linux / WSL / macOS without Xcode)
This repo is also a SwiftPM package so it can be built with [xtool](https://xtool.sh):

1. Install xtool and run `xtool setup` (authenticates with Apple and installs the Darwin SDK).  
   The SDK must be built from Apple's `Xcode.xip`; if `xtool dev build` says "Now generating the Darwin SDK", point it at a downloaded Xcode with `xtool sdk install /path/to/Xcode.xip`.
2. From the repo root: `xtool dev build` (add `--ipa` to produce an `.ipa`).
3. The app entry point and all sources live under `AirPodsSkiTracker/`; `xtool.yml` carries the bundle ID, Info.plist merge, and app icon.

Note: xtool targets iOS only. The companion watch app under `AirPodsSkiTrackerWatch/` still builds via Xcode/XcodeGen.

## Known limitations (v1)
- Edge angles are estimates relative to gravity; slope is approximated from GPS + barometric altitude.
- No pressure/weight distribution (AirPods have no pressure sensors) — biggest gap vs Carv.
- Motion streams from one bud at a time (~12 Hz per boot).
- AirPods are not weatherproof; use a waterproof pouch + leash.
- ~5 h battery; charge between sessions.

## Cloud build (Codemagic)
If your Mac can't run Xcode 15+ (macOS 12 or older), build in the cloud:
1. Sign up at https://codemagic.io (free tier available).
2. Connect this GitHub repo.
3. Codemagic auto-detects `codemagic.yaml`.
4. Run the `ios-build` workflow. It builds an unsigned IPA for sideloading.
5. Install on iPhone via AltStore or Sideloadly (free Apple ID; 7-day cert expiry, auto-refreshed by AltStore).

For TestFlight/App Store distribution, configure Apple Developer credentials in the Codemagic UI and uncomment the `publishing` block in `codemagic.yaml`.

```
AirPodsSkiTracker/
  AirPodsSkiTrackerApp.swift
  Info.plist
  Models/Run.swift
  Core/Metrics.swift
  Core/ReplayMath.swift
  Core/SkiMesh.swift
  Services/MotionManager.swift
  Services/RunRecorder.swift
  Services/SensorLogger.swift
  Views/DesignSystem.swift
  Views/ContentView.swift
  Views/RecordingView.swift
  Views/Boot3DView.swift
  Views/HistoryView.swift
  Views/RunDetailView.swift
  Views/RunReplayView.swift
  Views/ValidationView.swift
  Views/SettingsView.swift
AirPodsSkiTrackerWatch/
  AirPodsSkiTrackerWatchApp.swift
Tests/
  main.swift
Scripts/
  verify_core.sh
```
