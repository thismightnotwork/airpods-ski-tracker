import ExpoModulesCore
import CoreMotion

public class AirPodsMotionModule: Module {
    private let manager = CMHeadphoneMotionManager()
    private let queue = OperationQueue()
    private var isRunning = false

    public func definition() -> ModuleDefinition {
        Name("AirPodsMotion")

        Events("onMotion")

        Function("isAvailable") { () -> Bool in
            return self.manager.isDeviceMotionAvailable
        }

        Function("start") { () -> Void in
            guard self.manager.isDeviceMotionAvailable else { return }
            guard !self.isRunning else { return }
            self.isRunning = true
            self.manager.delegate = self
            self.manager.startDeviceMotionUpdates(to: self.queue) { motion, error in
                guard let m = motion else { return }
                let side: String = {
                    switch m.sensorLocation {
                    case .headphoneLeft: return "left"
                    case .headphoneRight: return "right"
                    default: return "unknown"
                    }
                }()
                self.sendEvent("onMotion", [
                    "timestamp": m.timestamp,
                    "side": side,
                    "roll": m.attitude.roll,
                    "pitch": m.attitude.pitch,
                    "yaw": m.attitude.yaw,
                    "userAccelMagnitude": sqrt(m.userAcceleration.x*m.userAcceleration.x + m.userAcceleration.y*m.userAcceleration.y + m.userAcceleration.z*m.userAcceleration.z),
                    "rotationRateMagnitude": sqrt(m.rotationRate.x*m.rotationRate.x + m.rotationRate.y*m.rotationRate.y + m.rotationRate.z*m.rotationRate.z),
                    "sensorLocationRaw": m.sensorLocation.rawValue
                ])
            }
        }

        Function("stop") { () -> Void in
            guard self.isRunning else { return }
            self.isRunning = false
            self.manager.stopDeviceMotionUpdates()
        }

        Function("calibrate") { (samples: [[String: Any]]) -> [String: Double] in
            var sums: [String: (sum: Double, n: Int)] = [:]
            for s in samples {
                guard let side = s["side"] as? String, side != "unknown" else { continue }
                guard let roll = s["roll"] as? Double else { continue }
                var e = sums[side] ?? (0, 0)
                e.sum += roll
                e.n += 1
                sums[side] = e
            }
            var result: [String: Double] = [:]
            for (side, e) in sums where e.n > 0 {
                result[side] = e.sum / Double(e.n)
            }
            return result
        }
    }
}

extension AirPodsMotionModule: CMHeadphoneMotionManagerDelegate {
    @objc public func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {}
    @objc public func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {}
}
