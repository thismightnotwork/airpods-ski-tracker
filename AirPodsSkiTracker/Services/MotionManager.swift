import Foundation
import CoreMotion
import Observation
import simd

/// A single motion sample from one boot (one AirPod).
struct BootSample {
    let timestamp: TimeInterval
    let side: BootSide
    let roll: Double
    let pitch: Double
    let yaw: Double
    let userAccelMagnitude: Double
    let rotationRateMagnitude: Double
    let sensorLocationRaw: Int
    /// Full attitude quaternion (x, y, z, w) — drives the 3D boot preview.
    let quat: simd_quatd
}

/// Neutral pose captured during calibration for one boot.
struct BootBaseline {
    var roll: Double
    var pitch: Double
    var yaw: Double
    var quat: simd_quatd
}

enum BootSide: String, CaseIterable { case left, right, unknown }

@Observable
final class MotionManager: NSObject {
    static let shared = MotionManager()

    private let manager = CMHeadphoneMotionManager()
    private let queue = OperationQueue()
    private var isRunning = false

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    /// True once the headphone-motion session is live AND samples (or a connect
    /// callback) confirm the AirPods are actually streaming.
    private(set) var isConnected: Bool = false

    /// Date of the most recent sample received (main thread). Used to show a
    /// live "receiving data" state instead of a one-shot connect flag.
    private(set) var lastSampleDate: Date?

    /// Last-seen date per bud, so the UI can show which bud is actually streaming.
    /// AirPods stream motion from ONE bud at a time; the other goes silent until
    /// it takes over the stream.
    private(set) var lastSampleDateBySide: [BootSide: Date] = [:]

    /// The bud that delivered the most recent sample.
    private(set) var activeSide: BootSide?

    /// True when a sample arrived within the last 2.5 s.
    var isReceiving: Bool {
        guard let last = lastSampleDate else { return false }
        return Date().timeIntervalSince(last) < 2.5
    }

    var lastError: String?

    /// Baseline roll (radians) captured during calibration, per side.
    var baselineRoll: [BootSide: Double] = [:]

    /// Full baseline pose per side (roll/pitch/yaw + quaternion) for the 3D preview.
    var baselines: [BootSide: BootBaseline] = [:]

    /// Consecutive steady samples per side, used to auto-zero a bud that never
    /// got calibrated (e.g. the stream handed over during the run). Without
    /// this the newly active bud reports 0° forever and no turns register.
    private var steadyStreak: [BootSide: Int] = [:]

    /// Only auto-zero during a run; before the run the explicit calibration
    /// flow decides the neutral pose.
    var autoZeroEnabled = false

    var samples: [BootSample] = []
    private let maxSamples = 60 * 60 // ~1 hour at ~1 Hz min; actual ~12 Hz

    /// Most recent sample per bud — O(1) access for the 3D preview and HUD
    /// (replaces repeated `samples.last(where:)` scans every frame).
    private(set) var latestBySide: [BootSide: BootSample] = [:]

    /// Whether a bud has EVER streamed this session (drives the swap hint).
    private(set) var everSeenBySide: [BootSide: Bool] = [:]

    /// Cheap UI snapshot, refreshed at ~12 Hz. Views read this instead of
    /// `samples` / `isBudLive()` so SwiftUI re-renders stay throttled. The 3D
    /// view deliberately bypasses this and reads the newest sample per frame.
    struct HUD {
        var receiving = false
        var leftLive = false
        var rightLive = false
        var leftSeen = false
        var rightSeen = false
        var leftAngle: Double = 0
        var rightAngle: Double = 0
        /// Fore/aft lean (pitch) in degrees, signed and baseline-relative.
        var leftPitch: Double = 0
        var rightPitch: Double = 0
        /// Rotation (yaw) in degrees, signed and baseline-relative.
        var leftYaw: Double = 0
        var rightYaw: Double = 0
        var leftEstimated = false
        var rightEstimated = false
    }
    private(set) var hud = HUD()
    private var lastHudPublish = Date.distantPast
    /// Keeps the HUD (and the live/estimated flags) fresh even when samples
    /// stop arriving during a bud handover.
    private var hudTimer: Timer?

    var onSample: ((BootSample) -> Void)?

    /// Who currently owns `onSample`, so a component can clear only its own
    /// handler. Without this, stopping a run wipes the diagnostics logger's
    /// chained handler (and vice versa).
    private(set) var onSampleOwner: String?

    /// Installs the sample handler and records its owner.
    func setSampleHandler(owner: String, _ handler: ((BootSample) -> Void)?) {
        onSample = handler
        onSampleOwner = handler == nil ? nil : owner
    }

    /// Clears the handler only if `owner` still owns it.
    func clearSampleHandler(owner: String) {
        guard onSampleOwner == owner else { return }
        onSample = nil
        onSampleOwner = nil
    }

    /// Optional raw-motion tap for the Phase 0 validation spike (CSV logging).
    var onRawMotion: ((CMDeviceMotion) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        queue.name = "airpods.motion"
        queue.maxConcurrentOperationCount = 1
    }

    func start() {
        guard manager.isDeviceMotionAvailable else {
            lastError = "Headphone motion not available. Check AirPods connection & permissions."
            return
        }
        startHUDTimer()
        guard !isRunning else { return }
        isRunning = true
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { self.lastError = error.localizedDescription }
                return
            }
            guard let m = motion else { return }
            let side: BootSide = {
                switch m.sensorLocation {
                case .headphoneLeft: return .left
                case .headphoneRight: return .right
                default: return .unknown
                }
            }()
            let att = m.attitude
            let ua = m.userAcceleration
            let rr = m.rotationRate
            let sample = BootSample(
                timestamp: m.timestamp,
                side: side,
                roll: att.roll,
                pitch: att.pitch,
                yaw: att.yaw,
                userAccelMagnitude: sqrt(ua.x*ua.x + ua.y*ua.y + ua.z*ua.z),
                rotationRateMagnitude: sqrt(rr.x*rr.x + rr.y*rr.y + rr.z*rr.z),
                sensorLocationRaw: m.sensorLocation.rawValue,
                quat: simd_quatd(ix: att.quaternion.x, iy: att.quaternion.y, iz: att.quaternion.z, r: att.quaternion.w)
            )
            DispatchQueue.main.async {
                self.samples.append(sample)
                if self.samples.count > self.maxSamples {
                    self.samples.removeFirst(self.samples.count - self.maxSamples)
                }
                self.lastSampleDate = Date()
                if sample.side != .unknown {
                    self.lastSampleDateBySide[sample.side] = Date()
                    self.latestBySide[sample.side] = sample
                    self.everSeenBySide[sample.side] = true
                    self.activeSide = sample.side
                    self.autoZeroIfSteady(sample)
                }
                if !self.isConnected { self.isConnected = true }
                self.publishHUD()
                self.onSample?(sample)
                self.onRawMotion?(m)
            }
        }
        // NOTE: do NOT set isConnected = true here. Connection state comes from
        // delegate callbacks and from the first received sample.
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        hudTimer?.invalidate()
        hudTimer = nil
        DispatchQueue.main.async {
            self.isConnected = false
            self.lastSampleDate = nil
            self.activeSide = nil
            self.hud = HUD()
        }
    }

    /// True when the given bud delivered a sample within the last `window` seconds.
    func isBudLive(_ side: BootSide, window: TimeInterval = 3.0) -> Bool {
        guard let last = lastSampleDateBySide[side] else { return false }
        return Date().timeIntervalSince(last) < window
    }

    /// Best pose source for one boot. The live 3D view calls this once per
    /// display frame so it follows the ~12–25 Hz sensor stream instead of the
    /// throttled SwiftUI snapshot. When only one bud is streaming, the other
    /// boot is a marked, display-only estimate.
    func poseFor(_ side: BootSide) -> (sample: BootSample?, baseline: BootBaseline?, estimated: Bool) {
        if isBudLive(side), let s = latestBySide[side], let b = baselines[side] {
            return (s, b, false)
        }
        let other: BootSide = side == .left ? .right : .left
        if isBudLive(other), let s = latestBySide[other], let b = baselines[other] {
            return (s, b, true)
        }
        // Nothing fresh: callers render upright instead of holding a stale angle.
        return (nil, nil, false)
    }

    /// Refreshes `hud`, throttled to ~12 Hz. Called on the main thread whenever
    /// a sample arrives and by `hudTimer` so the live flags expire even if the
    /// active bud stops streaming mid-handover.
    private func publishHUD(force: Bool = false) {
        let now = Date()
        if !force, now.timeIntervalSince(lastHudPublish) < 0.08 { return }
        lastHudPublish = now

        var h = HUD()
        if let last = lastSampleDate {
            h.receiving = now.timeIntervalSince(last) < 2.5
        }
        h.leftSeen = everSeenBySide[.left] == true
        h.rightSeen = everSeenBySide[.right] == true

        func apply(_ side: BootSide, to angles: inout (edge: Double, pitch: Double, yaw: Double)) {
            let pose = poseFor(side)
            guard let s = pose.sample, let b = pose.baseline else { return }
            angles = SkiMetrics.relativeAngles(
                roll: s.roll, pitch: s.pitch, yaw: s.yaw,
                baselineRoll: b.roll, baselinePitch: b.pitch, baselineYaw: b.yaw
            )
            if side == .left {
                h.leftLive = !pose.estimated
                h.leftEstimated = pose.estimated
            } else {
                h.rightLive = !pose.estimated
                h.rightEstimated = pose.estimated
            }
        }

        var left: (edge: Double, pitch: Double, yaw: Double) = (0, 0, 0)
        var right: (edge: Double, pitch: Double, yaw: Double) = (0, 0, 0)
        apply(.left, to: &left)
        h.leftAngle = left.edge
        h.leftPitch = left.pitch
        h.leftYaw = left.yaw
        apply(.right, to: &right)
        h.rightAngle = right.edge
        h.rightPitch = right.pitch
        h.rightYaw = right.yaw

        hud = h
    }

    /// Runs a light 10 Hz timer on the main run loop so the HUD updates even
    /// when no samples are arriving (stream handover, bud removed, etc.).
    private func startHUDTimer() {
        guard hudTimer == nil else { return }
        let timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
            self?.publishHUD(force: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        hudTimer = timer
    }

    /// Starts updates if not already running; safe to call on view appear so
    /// connection callbacks flow before the user hits Record.
    func startIfNeeded() {
        guard manager.isDeviceMotionAvailable else { return }
        start()
    }

    func clearSamples() {
        samples.removeAll()
        lastSampleDate = nil
        lastSampleDateBySide = [:]
        latestBySide = [:]
        everSeenBySide = [:]
        activeSide = nil
        steadyStreak = [:]
        publishHUD(force: true)
    }

    /// Clears the neutral pose so the next run must be calibrated again.
    func resetCalibration() {
        baselineRoll.removeAll()
        baselines.removeAll()
        steadyStreak.removeAll()
        publishHUD(force: true)
    }

    /// A bud that has no baseline yet is zeroed once it has been still for
    /// ~1.5 s (standing on flat ground or riding a lift). This matters because
    /// AirPods stream from one bud at a time: after a handover the new bud can
    /// be the only source of turns, and without a baseline it would read 0°.
    /// The long steady gate avoids capturing a baseline mid-carve.
    private func autoZeroIfSteady(_ sample: BootSample) {
        guard autoZeroEnabled, baselineRoll[sample.side] == nil else { return }
        let steady = sample.rotationRateMagnitude < 0.20
            && sample.userAccelMagnitude < 0.25
        if steady {
            let n = (steadyStreak[sample.side] ?? 0) + 1
            steadyStreak[sample.side] = n
            if n >= 15 {
                baselineRoll[sample.side] = sample.roll
                baselines[sample.side] = BootBaseline(
                    roll: sample.roll,
                    pitch: sample.pitch,
                    yaw: sample.yaw,
                    quat: sample.quat
                )
                steadyStreak[sample.side] = 0
            }
        } else {
            steadyStreak[sample.side] = 0
        }
    }

    func calibrate(samples window: [BootSample]) {
        var sums: [BootSide: (sumRoll: Double, sumPitch: Double, sumYaw: Double, n: Int)] = [:]
        var quats: [BootSide: [simd_quatd]] = [:]
        for s in window where s.side != .unknown {
            var e = sums[s.side] ?? (0, 0, 0, 0)
            e.sumRoll += s.roll
            e.sumPitch += s.pitch
            e.sumYaw += s.yaw
            e.n += 1
            sums[s.side] = e
            quats[s.side, default: []].append(s.quat)
        }
        for (side, e) in sums where e.n > 0 {
            let roll = e.sumRoll / Double(e.n)
            let pitch = e.sumPitch / Double(e.n)
            let yaw = e.sumYaw / Double(e.n)
            baselineRoll[side] = roll
            baselines[side] = BootBaseline(
                roll: roll,
                pitch: pitch,
                yaw: yaw,
                quat: SkiMetrics.averageQuaternion(quats[side] ?? []) ?? simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
            )
        }
    }

    /// Baseline-corrected edge angle in degrees (signed). Positive = one direction.
    /// Returns 0 for a side that was never calibrated, so a late-streaming or
    /// uncalibrated bud can't inject raw roll into turns/metrics.
    func edgeAngleDegrees(_ sample: BootSample) -> Double {
        guard let base = baselines[sample.side] else { return 0 }
        return SkiMetrics.relativeAngles(
            roll: sample.roll, pitch: sample.pitch, yaw: sample.yaw,
            baselineRoll: base.roll, baselinePitch: base.pitch, baselineYaw: base.yaw
        ).edge
    }
}

extension MotionManager: CMHeadphoneMotionManagerDelegate {
    @objc func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { self.isConnected = true }
    }
    @objc func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async {
            self.isConnected = false
            self.lastSampleDate = nil
        }
    }
}