# AirPods Ski Tracker — Agent Instructions (for OpenCode on macOS)

## Project
iOS + watchOS app. Mounts one AirPod on each ski boot, reads motion via `CMHeadphoneMotionManager`, tracks edge angle/turns/g-force/L-R symmetry. v1 = record & review.

## Environment (macOS)
- Xcode 15+ required. Build on a **physical iPhone** (simulator has no AirPods motion).
- Swift 5.9+, iOS 17+ / watchOS 10+ deployment targets (SwiftData + @Observable).

## First-time setup
1. Open Xcode → create new **iOS App** project (SwiftUI, Swift, SwiftData) named `AirPodsSkiTracker`.
2. Drag in all files under `AirPodsSkiTracker/` (keep folder structure). Add to app target.
3. Replace/augment Info.plist with the provided keys (motion + location usage descriptions, UIBackgroundModes=location).
4. Add a **Watch App** target; drag in `AirPodsSkiTrackerWatch/`.
5. Set deployment targets iOS 17.0 / watchOS 10.0.
6. Build & run on device.

## Key constraints (read before editing)
- AirPods motion streams from **one bud at a time**, tagged with `sensorLocation`. Bucket samples by side.
- **Automatic Ear Detection must be OFF** or motion stops when boots leave the ground. Document this; don't work around in code.
- IMU attitude is relative to gravity, not slope. Slope estimated from GPS+baro; label metric "edge angle (est.)".
- No pressure sensors → can't do pressure/weight metrics. Don't fake them.
- AirPods on boots can't play coaching audio → defer audio coaching to v2.
- Vibration corrupts gravity vector → filter heavily; compute angles in stable turn phases.

## Roadmap
- Phase 0 (NEXT): sensor validation spike — minimal app logging raw `CMDeviceMotion` (roll/pitch/yaw per side) to CSV + plot. Validate on snow before trusting pipeline.
- Phase 1: full iOS app (already scaffolded; needs tuning).
- Phase 2: Watch companion sync via WatchConnectivity.
- Phase 3: slope fusion tuning, export (GPX/CSV), App Store prep.

## Files
See README.md.

## When asked to "build"
Run `xcodebuild -scheme AirPodsSkiTracker -destination 'platform=iOS,name=<device>' build` after setting up the project. There is no Package.swift; it's an Xcode project.
