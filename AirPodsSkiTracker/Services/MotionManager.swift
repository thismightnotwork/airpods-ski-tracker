import Foundation
import CoreMotion

/// A single motion sample from one boot (one AirPod).
struct BootSample {
    let timestamp: TimeInterval
    let side: BootSide
    let roll: Double
    let pitch: Double
    let yaw: Double
    let userAccelMagnitude: Double
    let rotationRateMagnitude: Double
}

enum BootSide { case left, right, unknown }

@Observable
final class MotionManager {
    static let shared = MotionManager()

    private let manager = CMHeadphoneMotionManager()
    private let queue = OperationQueue()
    private var isRunning = false

    var isAvailable: Bool { manager.isDeviceMotionAvailable }
    var isConnected: Bool = false
    var lastError: String?

    var baselineRoll: [BootSide: Double] = [:]

    var samples: [BootSample] = []
    private let maxSamples = 60 * 25

    var onSample: ((BootSample) -> Void)?

    init() {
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
                case .left: return .left
                case .right: return .right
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
                rotationRateMagnitude: sqrt(rr.x*rr.x + rr.y*rr.y + rr.z*rr.z)
            )
            DispatchQueue.main.async {
                self.samples.append(sample)
                if self.samples.count > self.maxSamples { self.samples.removeFirst(self.samples.count - self.maxSamples) }
                self.onSample?(sample)
            }
        }
        DispatchQueue.main.async { self.isConnected = true }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        DispatchQueue.main.async { self.isConnected = false }
    }

    func calibrate(samples window: [BootSample]) {
        var sums: [BootSide: (sum: Double, n: Int)] = [:]
        for s in window {
            var e = sums[s.side] ?? (0, 0)
            e.sum += s.roll
            e.n += 1
            sums[s.side] = e
        }
        for (side, e) in sums where e.n > 0 {
            baselineRoll[side] = e.sum / Double(e.n)
        }
    }

    func edgeAngleDegrees(_ sample: BootSample) -> Double {
        let base = baselineRoll[sample.side] ?? 0
        return (sample.roll - base) * 180.0 / .pi
    }
}

extension MotionManager: CMHeadphoneMotionManagerDelegate {
    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { self.isConnected = true }
    }
    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { self.isConnected = false }
    }
}
