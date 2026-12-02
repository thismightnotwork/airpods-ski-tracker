import Foundation
import CoreLocation
import CoreMotion
import Observation

/// Detects turns from a stream of BootSamples + GPS speed.
/// A turn is segmented on roll zero-crossings while moving.
final class TurnDetector {
    private var currentTurnStart: Date?
    private var currentSide: String = "L"
    private var currentMaxLeft: Double = 0
    private var currentMaxRight: Double = 0
    private var currentPeakAccel: Double = 0
    private var currentRollSeries: [Double] = []
    private var turnIndex: Int = 0
    private let motion: MotionManager

    init(motion: MotionManager) { self.motion = motion }

    /// Feed a sample. Returns a completed Turn when a turn boundary is crossed.
    func feed(sample: BootSample, speedMps: Double) -> Turn? {
        // Baseline-corrected absolute edge angle (degrees) for extrema tracking.
        let edgeDeg = abs(motion.edgeAngleDegrees(sample))

        if sample.side == .left { currentMaxLeft = max(currentMaxLeft, edgeDeg) }
        if sample.side == .right { currentMaxRight = max(currentMaxRight, edgeDeg) }
        currentPeakAccel = max(currentPeakAccel, sample.userAccelMagnitude)
        currentRollSeries.append(edgeDeg)

        // Boundary: roll near zero while moving (speed > 2 m/s) after enough samples.
        let isBoundary = speedMps > 2.0 && edgeDeg < 3.0 && currentRollSeries.count > 10
        guard isBoundary else { return nil }

        // Finalize current turn
        guard let start = currentTurnStart else {
            currentTurnStart = Date()
            currentRollSeries = []
            currentMaxLeft = 0
            currentMaxRight = 0
            currentPeakAccel = 0
            return nil
        }
        let turn = Turn(index: turnIndex, startedAt: start, side: currentSide)
        turn.durationSec = Date().timeIntervalSince(start)
        turn.maxEdgeAngleLeftDeg = currentMaxLeft
        turn.maxEdgeAngleRightDeg = currentMaxRight
        turn.peakGForce = currentPeakAccel / 9.81
        turn.earlyEdgingScore = SkiMetrics.earlyEdgingScore(currentRollSeries)

        // Reset
        turnIndex += 1
        currentTurnStart = Date()
        currentSide = (currentSide == "L") ? "R" : "L"
        currentMaxLeft = 0
        currentMaxRight = 0
        currentPeakAccel = 0
        currentRollSeries = []
        return turn
    }

    func reset() {
        currentTurnStart = nil
        currentSide = "L"
        currentMaxLeft = 0
        currentMaxRight = 0
        currentPeakAccel = 0
        currentRollSeries = []
        turnIndex = 0
    }

}

/// Records a ski run: motion + GPS + turn segmentation.
@Observable
final class RunRecorder {
    let motion: MotionManager = .shared
    private var detector: TurnDetector
    private let locationManager = CLLocationManager()
    private var run: Run?
    private var locationDelegate: LocationDelegate?

    var isRecording = false
    var currentRun: Run? { run }
    var currentSpeedMps: Double = 0
    var turnCount: Int = 0
    var lastLocation: CLLocation?
    var distanceMeters: Double = 0
    var verticalDropMeters: Double = 0

    // Replay capture
    private var trackPoints: [TrackPoint] = []
    private var motionLog: [MotionPoint] = []
    private var runStart = Date()
    private var lastLoggedMotionT: Double = -1
    private let motionLogCap = 30000 // ~2.5 h at ~3.3 Hz

    init() { detector = TurnDetector(motion: motion) }

    func start() {
        let r = Run()
        run = r
        turnCount = 0
        distanceMeters = 0
        verticalDropMeters = 0
        lastLocation = nil
        runStart = Date()
        trackPoints = []
        motionLog = []
        lastLoggedMotionT = -1
        detector.reset()
        isRecording = true

        motion.clearSamples()
        motion.onSample = { [weak self] sample in
            guard let self, let r = self.run else { return }
            if let turn = self.detector.feed(sample: sample, speedMps: self.currentSpeedMps) {
                r.turns.append(turn)
                self.turnCount = r.turns.count
            }
            // Decimated baseline-relative motion log for the 3D replay.
            let t = Date().timeIntervalSince(self.runStart)
            if t - self.lastLoggedMotionT >= 0.3,
               self.motionLog.count < self.motionLogCap,
               sample.side != .unknown,
               let baseline = self.motion.baselines[sample.side] {
                self.lastLoggedMotionT = t
                let rel = SkiMetrics.relativeAttitude(current: sample.quat, baseline: baseline.quat)
                let side: Int = sample.side == .left ? 0 : 1
                self.motionLog.append(MotionPoint(t: t, side: side, quat: rel))
            }
        }

        locationDelegate = LocationDelegate { [weak self] loc in
            guard let self else { return }
            self.currentSpeedMps = max(0, loc.speed)
            if let r = self.run {
                r.maxSpeedMps = max(r.maxSpeedMps, loc.speed)
                if let prev = self.lastLocation {
                    self.distanceMeters += loc.distance(from: prev)
                    let drop = prev.altitude - loc.altitude
                    if drop > 0 { self.verticalDropMeters += drop }
                }
                self.lastLocation = loc
                r.distanceMeters = self.distanceMeters
                r.verticalDropMeters = self.verticalDropMeters
                self.trackPoints.append(TrackPoint(
                    lat: loc.coordinate.latitude,
                    lon: loc.coordinate.longitude,
                    alt: loc.altitude,
                    t: Date().timeIntervalSince(self.runStart),
                    speed: max(0, loc.speed)
                ))
            }
        }
        locationManager.delegate = locationDelegate
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.activityType = .fitness
        // Only enable background updates when Always is granted — setting this
        // without the entitlement/background mode crashes the app.
        if locationManager.authorizationStatus == .authorizedAlways {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
        locationManager.startUpdatingLocation()

        motion.start()
    }

    func stop() -> Run? {
        motion.stop()
        locationManager.stopUpdatingLocation()
        isRecording = false
        if let r = run {
            r.endedAt = .now
            r.turnCount = r.turns.count
            r.trackData = try? JSONEncoder().encode(trackPoints)
            r.motionLogData = try? JSONEncoder().encode(motionLog)
            r.distanceMeters = distanceMeters
            r.verticalDropMeters = verticalDropMeters
            if !r.turns.isEmpty {
                let peaks = r.turns.map { max($0.maxEdgeAngleLeftDeg, $0.maxEdgeAngleRightDeg) }
                r.avgEdgeAngleDeg = peaks.reduce(0, +) / Double(peaks.count)
                r.maxEdgeAngleDeg = peaks.max() ?? 0
                r.maxGForce = r.turns.map { $0.peakGForce }.max() ?? 0
                let lefts = r.turns.map { $0.maxEdgeAngleLeftDeg }
                let rights = r.turns.map { $0.maxEdgeAngleRightDeg }
                r.edgeSimilarity = SkiMetrics.edgeSimilarity(lefts: lefts, rights: rights)
            }
        }
        let finished = run
        run = nil
        motion.onSample = nil
        return finished
    }
}

private final class LocationDelegate: NSObject, CLLocationManagerDelegate {
    let onLocation: (CLLocation) -> Void
    init(onLocation: @escaping (CLLocation) -> Void) { self.onLocation = onLocation }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let l = locations.last { onLocation(l) }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }
}