import Foundation
import CoreMotion
import Observation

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

    /// True when a sample arrived within the last 2.5 s.
    var isReceiving: Bool {
        guard let last = lastSampleDate else { return false }
        return Date().timeIntervalSince(last) < 2.5
    }

    var lastError: String?

    /// Baseline roll (radians) captured during calibration, per side.
    var baselineRoll: [BootSide: Double] = [:]

    var samples: [BootSample] = []
    private let maxSamples = 60 * 60 // ~1 hour at ~1 Hz min; actual ~12 Hz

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
                sensorLocationRaw: m.sensorLocation.rawValue
            )
            DispatchQueue.main.async {
                self.samples.append(sample)
                if self.samples.count > self.maxSamples {
                    self.samples.removeFirst(self.samples.count - self.maxSamples)
                }
                self.lastSampleDate = Date()
                if !self.isConnected { self.isConnected = true }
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
        }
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
        var sums: [BootSide: (sum: Double, n: Int)] = [:]
        for s in window where s.side != .unknown {
            var e = sums[s.side] ?? (0, 0)
            e.sum += s.roll
            e.n += 1
            sums[s.side] = e
        }
        for (side, e) in sums where e.n > 0 {
            baselineRoll[side] = e.sum / Double(e.n)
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