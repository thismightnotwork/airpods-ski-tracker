import Foundation
import CoreLocation
import CoreMotion
import Observation

/// State-machine turn detector.
/// Enters a turn when the baseline-relative edge angle exceeds `onThreshold`
/// while moving; closes the turn after `offSamples` consecutive near-neutral
/// samples. Turn side comes from the roll SIGN (positive roll = right turn) —
/// not blind alternation — and jitter "turns" (too short / too shallow) are
/// discarded. Per-boot peaks come from whichever bud streamed during the turn.
final class TurnDetector {
    private enum Phase { case idle, turning }

    private var phase: Phase = .idle
    private var turnStart: Date?
    private var turnSign: Double = 1        // +1 right, -1 left
    private var maxLeft: Double = 0         // per-boot peak |edge| in this turn
    private var maxRight: Double = 0
    private var peakSigned: Double = 0      // signed peak in the turn direction
    private var peakAccel: Double = 0
    private var series: [Double] = []       // signed angle trace
    private var belowCount = 0
    private var turnIndex = 0

    private let onThreshold = 10.0          // deg: |angle| needed to enter
    private let offThreshold = 4.0          // deg: |angle| counts as neutral
    private let offSamples = 3              // consecutive neutral samples to close
    private let minPeak = 8.0               // discard jitter
    private let minDuration: TimeInterval = 0.25

    private let motion: MotionManager

    init(motion: MotionManager) { self.motion = motion }

    /// Feed a sample. Returns a completed Turn when a turn closes.
    func feed(sample: BootSample, speedMps: Double) -> Turn? {
        let angle = motion.edgeAngleDegrees(sample) // signed, degrees

        switch phase {
        case .idle:
            guard speedMps > 2.0, abs(angle) > onThreshold else { return nil }
            phase = .turning
            turnSign = angle >= 0 ? 1 : -1
            turnStart = Date()
            peakSigned = angle
            series = [angle]
            belowCount = 0
            maxLeft = 0
            maxRight = 0
            peakAccel = 0
            if sample.side == .left { maxLeft = abs(angle) }
            else if sample.side == .right { maxRight = abs(angle) }
            peakAccel = sample.userAccelMagnitude
            return nil

        case .turning:
            series.append(angle)
            if angle * turnSign > 0 { peakSigned = max(peakSigned, angle) }
            if sample.side == .left { maxLeft = max(maxLeft, abs(angle)) }
            else if sample.side == .right { maxRight = max(maxRight, abs(angle)) }
            peakAccel = max(peakAccel, sample.userAccelMagnitude)
            belowCount = abs(angle) < offThreshold ? belowCount + 1 : 0
            guard belowCount >= offSamples else { return nil }

            // Capture before resetting.
            let start = turnStart ?? Date()
            let duration = Date().timeIntervalSince(start)
            let peak = abs(peakSigned)
            let peakL = maxLeft
            let peakR = maxRight
            let peakG = peakAccel
            let edgeSeries = series

            phase = .idle
            turnStart = nil
            series = []
            maxLeft = 0
            maxRight = 0
            peakAccel = 0
            belowCount = 0

            guard duration >= minDuration, peak >= minPeak else { return nil }

            let turn = Turn(index: turnIndex, startedAt: start, side: turnSign > 0 ? "R" : "L")
            turn.durationSec = duration
            turn.maxEdgeAngleLeftDeg = peakL
            turn.maxEdgeAngleRightDeg = peakR
            turn.peakGForce = peakG / 9.81
            turn.earlyEdgingScore = SkiMetrics.earlyEdgingScore(edgeSeries.map { abs($0) })
            turnIndex += 1
            return turn
        }
    }

    func reset() {
        phase = .idle
        turnStart = nil
        turnSign = 1
        maxLeft = 0
        maxRight = 0
        peakSigned = 0
        peakAccel = 0
        series = []
        belowCount = 0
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