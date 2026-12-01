import Foundation
import CoreLocation
import CoreMotion

/// Detects turns from a stream of BootSamples + GPS speed.
/// A turn is segmented on yaw/roll zero-crossings of the primary (left or right) boot.
final class TurnDetector {
    private var currentTurnStart: Date?
    private var currentSide: String = "L"
    private var currentMaxLeft: Double = 0
    private var currentMaxRight: Double = 0
    private var currentPeakG: Double = 0
    private var currentRollSeries: [Double] = []
    private var turnIndex: Int = 0

    /// Feed a sample. Returns a completed Turn when a turn boundary is crossed.
    func feed(sample: BootSample, speedMps: Double) -> Turn? {
        let angle = abs(sample.roll) // placeholder; real uses baseline-corrected
        // Update current turn extrema
        if sample.side == .left { currentMaxLeft = max(currentMaxLeft, angle) }
        if sample.side == .right { currentMaxRight = max(currentMaxRight, angle) }
        currentPeakG = max(currentPeakG, sample.userAccelMagnitude)
        currentRollSeries.append(angle)

        // Boundary: roll crosses zero while moving (speed > 2 m/s)
        let isBoundary = speedMps > 2.0 && angle < 0.05 && currentRollSeries.count > 10
        guard isBoundary else { return nil }

        // Finalize current turn
        guard let start = currentTurnStart else {
            currentTurnStart = Date()
            currentRollSeries = []
            return nil
        }
        let turn = Turn(index: turnIndex, startedAt: start, side: currentSide)
        turn.durationSec = Date().timeIntervalSince(start)
        turn.maxEdgeAngleLeftDeg = currentMaxLeft * 180 / .pi
        turn.maxEdgeAngleRightDeg = currentMaxRight * 180 / .pi
        turn.peakGForce = currentPeakG / 9.81
        turn.earlyEdgingScore = earlyEdging(currentRollSeries)

        // Reset
        turnIndex += 1
        currentTurnStart = Date()
        currentSide = (currentSide == "L") ? "R" : "L"
        currentMaxLeft = 0
        currentMaxRight = 0
        currentPeakG = 0
        currentRollSeries = []
        return turn
    }

    private func earlyEdging(_ series: [Double]) -> Double {
        // Fraction of turn spent building edge before peak; higher = earlier edging.
        guard series.count > 4 else { return 0 }
        let peakIdx = series.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
        return Double(peakIdx) / Double(series.count)
    }
}

/// Records a ski run: motion + GPS + turn segmentation.
@Observable
final class RunRecorder {
    let motion: MotionManager = .shared
    private let detector = TurnDetector()
    private let locationManager = CLLocationManager()
    private var run: Run?
    private var locationDelegate: LocationDelegate?

    var isRecording = false
    var currentRun: Run? { run }
    var currentSpeedMps: Double = 0
    var turnCount: Int = 0

    func start() {
        let r = Run()
        run = r
        turnCount = 0
        isRecording = true

        motion.onSample = { [weak self] sample in
            guard let self, let r = self.run else { return }
            if let turn = self.detector.feed(sample: sample, speedMps: self.currentSpeedMps) {
                r.turns.append(turn)
                self.turnCount = r.turns.count
            }
        }
        motion.start()

        locationDelegate = LocationDelegate { [weak self] loc in
            guard let self else { return }
            self.currentSpeedMps = loc.speed
            if let r = self.run {
                r.maxSpeedMps = max(r.maxSpeedMps, loc.speed)
            }
        }
        locationManager.delegate = locationDelegate
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.activityType = .fitness
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.startUpdatingLocation()
    }

    func stop() -> Run? {
        motion.stop()
        locationManager.stopUpdatingLocation()
        isRecording = false
        // Finalize metrics
        if let r = run {
            r.endedAt = .now
            r.turnCount = r.turns.count
            if !r.turns.isEmpty {
                r.avgEdgeAngleDeg = r.turns.map { max($0.maxEdgeAngleLeftDeg, $0.maxEdgeAngleRightDeg) }.reduce(0,+) / Double(r.turns.count)
                r.maxEdgeAngleDeg = r.turns.map { max($0.maxEdgeAngleLeftDeg, $0.maxEdgeAngleRightDeg) }.max() ?? 0
                r.maxGForce = r.turns.map { $0.peakGForce }.max() ?? 0
                let lefts = r.turns.map { $0.maxEdgeAngleLeftDeg }
                let rights = r.turns.map { $0.maxEdgeAngleRightDeg }
                let lMean = lefts.reduce(0,+)/Double(lefts.count)
                let rMean = rights.reduce(0,+)/Double(rights.count)
                let denom = max(lMean, rMean)
                r.edgeSimilarity = denom > 0 ? 1 - abs(lMean - rMean)/denom : 0
            }
        }
        let finished = run
        run = nil
        return finished
    }
}

private final class LocationDelegate: NSObject, CLLocationManagerDelegate {
    let onLocation: (CLLocation) -> Void
    init(onLocation: @escaping (CLLocation) -> Void) { self.onLocation = onLocation }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let l = locations.last { onLocation(l) }
    }
}
