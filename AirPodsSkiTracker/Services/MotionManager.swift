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

    var samples: [BootSample] = []
    private let maxSamples = 60 * 60 // ~1 hour at ~1 Hz min; actual ~12 Hz

    /// Most recent sample per bud — O(1) access for the 3D preview and HUD
    /// (replaces repeated `samples.last(where:)` scans every frame).
    private(set) var latestBySide: [BootSide: BootSample] = [:]

    /// Whether a bud has EVER streamed this session (drives the swap hint).
    private(set) var everSeenBySide: [BootSide: Bool] = [:]

    /// Cheap UI snapshot, refreshed at most ~4 Hz. Views read this instead of
    /// `samples` / `isBudLive()` so SwiftUI re-renders stay throttled.
    struct HUD {
        var receiving = false
        var leftLive = false
        var rightLive = false
        var leftSeen = false
        var rightSeen = false
        var leftAngle: Double = 0
        var rightAngle: Double = 0
        var leftEstimated = false
        var rightEstimated = false
    }
    private(set) var hud = HUD()
    private var lastHudPublish = Date.distantPast

    var onSample: ((BootSample) -> Void)?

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

    /// Refreshes `hud`, throttled to ~4 Hz. Called on the main thread whenever
    /// a sample arrives; recomputes only after the throttle window elapses.
    private func publishHUD() {
        let now = Date()
        guard now.timeIntervalSince(lastHudPublish) >= 0.25 else { return }
        lastHudPublish = now

        var h = HUD()
        if let last = lastSampleDate {
            h.receiving = now.timeIntervalSince(last) < 2.5
        }
        h.leftSeen = everSeenBySide[.left] == true
        h.rightSeen = everSeenBySide[.right] == true

        func measuredAngle(_ side: BootSide) -> Double? {
            guard let s = latestBySide[side] else { return nil }
            let base = baselineRoll[side] ?? 0
            return (s.roll - base) * 180.0 / .pi
        }
        /// Display-only estimate: while one bud streams, the other boot's roll
        /// plane is nearly identical, so the streaming bud's angle stands in.
        func estimatedAngle(_ side: BootSide) -> Double? {
            let other: BootSide = side == .left ? .right : .left
            guard isBudLive(other), let s = latestBySide[other] else { return nil }
            let base = baselineRoll[other] ?? 0
            return (s.roll - base) * 180.0 / .pi
        }

        if let a = measuredAngle(.left) {
            h.leftAngle = a
            h.leftLive = isBudLive(.left)
        } else if let e = estimatedAngle(.left) {
            h.leftAngle = e
            h.leftEstimated = true
        }
        if let a = measuredAngle(.right) {
            h.rightAngle = a
            h.rightLive = isBudLive(.right)
        } else if let e = estimatedAngle(.right) {
            h.rightAngle = e
            h.rightEstimated = true
        }
        hud = h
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
    func edgeAngleDegrees(_ sample: BootSample) -> Double {
        let base = baselineRoll[sample.side] ?? 0
        return (sample.roll - base) * 180.0 / .pi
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