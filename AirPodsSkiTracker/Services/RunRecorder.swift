import Foundation
import CoreLocation
import CoreMotion
import Observation

/// State-machine turn detector.
///
/// A turn opens when the baseline-relative edge angle exceeds `onThreshold`
/// while moving, and closes after `offSamples` consecutive near-neutral
/// samples — or immediately when the edge crosses hard to the other side
/// (linked carves with no neutral gap).
///
/// The turn direction is taken from the GPS course change when it is reliable
/// (so a mirrored AirPod mount can't flip left/right), falling back to the
/// roll sign. Jitter turns that are too short or too shallow are discarded.
final class TurnDetector {
    private enum Phase { case idle, turning }

    private var phase: Phase = .idle
    /// Monotonic sample timestamps (seconds since boot), not wall-clock, so a
    /// burst processed late by the main thread can't compress a turn below
    /// `minDuration` and get it discarded.
    private var turnStartTS: Double?
    private var turnSign: Double = 1        // +1 right, -1 left (roll fallback)
    private var maxLeft: Double = 0         // per-boot peak |edge| in this turn
    private var maxRight: Double = 0
    private var peakAccel: Double = 0
    private var series: [Double] = []       // signed angle trace
    private var belowCount = 0
    private var turnIndex = 0
    private var startCourse: Double?
    private var lastCourse: Double?
    /// Consecutive samples past the opposite threshold — a single noisy sample
    /// (or a bud handover) must not split one physical turn into two.
    private var oppositeCount = 0
    private var lastSampleSide: BootSide?

    private let onThreshold = 10.0          // deg: |angle| needed to enter
    private let offThreshold = 4.0          // deg: |angle| counts as neutral
    private let offSamples = 3              // consecutive neutral samples to close
    private let minPeak = 8.0               // discard jitter
    private let minDuration: TimeInterval = 0.25
    private let minCourseDelta = 12.0       // deg: reliable GPS turn direction

    private let motion: MotionManager

    init(motion: MotionManager) { self.motion = motion }

    /// Feed a sample. Returns a completed Turn when a turn closes.
    /// `moving` is true when the skier is actually sliding: GPS speed when a
    /// fresh fix exists, otherwise rotation rate, so turns still register when
    /// location is denied or the fix is late/stale.
    func feed(sample: BootSample, moving: Bool, course: Double?) -> Turn? {
        let angle = motion.edgeAngleDegrees(sample)
        let validCourse = course.flatMap { $0 >= 0 ? $0 : nil }

        switch phase {
        case .idle:
            guard moving, abs(angle) > onThreshold else { return nil }
            begin(angle: angle, sample: sample, course: validCourse)
            return nil

        case .turning:
            // Ignore the first sample from a newly active bud: the handover
            // itself is not a new turn, and a mirrored mount can flip the sign.
            if let lastSide = lastSampleSide, lastSide != sample.side {
                lastSampleSide = sample.side
                oppositeCount = 0
                return nil
            }
            lastSampleSide = sample.side

            // Hard reversal: the edge went straight from one side to the other.
            // Require two consecutive samples so one glitch can't split a turn.
            if angle * turnSign < -onThreshold {
                oppositeCount += 1
                guard oppositeCount >= 2 else { return nil }
                let closed = finish(at: sample.timestamp)
                begin(angle: angle, sample: sample, course: validCourse)
                return closed
            }
            oppositeCount = 0

            series.append(angle)
            if sample.side == .left { maxLeft = max(maxLeft, abs(angle)) }
            else if sample.side == .right { maxRight = max(maxRight, abs(angle)) }
            peakAccel = max(peakAccel, sample.userAccelMagnitude)
            if let c = validCourse { lastCourse = c }

            belowCount = abs(angle) < offThreshold ? belowCount + 1 : 0
            guard belowCount >= offSamples else { return nil }
            return finish(at: sample.timestamp)
        }
    }

    private func begin(angle: Double, sample: BootSample, course: Double?) {
        phase = .turning
        turnSign = angle >= 0 ? 1 : -1
        turnStartTS = sample.timestamp
        lastSampleSide = sample.side
        oppositeCount = 0
        series = [angle]
        belowCount = 0
        maxLeft = 0
        maxRight = 0
        peakAccel = sample.userAccelMagnitude
        startCourse = course
        lastCourse = course
        if sample.side == .left { maxLeft = abs(angle) }
        else if sample.side == .right { maxRight = abs(angle) }
    }

    private func finish(at endTS: Double) -> Turn? {
        let startTS = turnStartTS ?? endTS
        let duration = max(0, endTS - startTS)
        let start = Date()
        let peak = series.map { abs($0) }.max() ?? 0
        let peakL = maxLeft
        let peakR = maxRight
        let peakG = peakAccel
        let sign = turnSign
        let c0 = startCourse
        let c1 = lastCourse
        let edgeSeries = series

        phase = .idle
        turnStartTS = nil
        turnSign = 1
        series = []
        maxLeft = 0
        maxRight = 0
        peakAccel = 0
        belowCount = 0
        oppositeCount = 0
        lastSampleSide = nil
        startCourse = nil
        lastCourse = nil

        guard duration >= minDuration, peak >= minPeak else { return nil }

        // GPS course change is the source of truth for direction when valid.
        var side = sign > 0 ? "R" : "L"
        if let c0, let c1 {
            let delta = SkiMetrics.courseDelta(from: c0, to: c1)
            if abs(delta) >= minCourseDelta {
                side = delta > 0 ? "R" : "L"
            }
        }

        let turn = Turn(index: turnIndex, startedAt: start, side: side)
        turn.durationSec = duration
        turn.maxEdgeAngleLeftDeg = peakL
        turn.maxEdgeAngleRightDeg = peakR
        turn.peakGForce = peakG
        turn.earlyEdgingScore = SkiMetrics.earlyEdgingScore(edgeSeries.map { abs($0) })
        turnIndex += 1
        return turn
    }

    func reset() {
        phase = .idle
        turnStartTS = nil
        turnSign = 1
        maxLeft = 0
        maxRight = 0
        peakAccel = 0
        series = []
        belowCount = 0
        oppositeCount = 0
        lastSampleSide = nil
        startCourse = nil
        lastCourse = nil
        turnIndex = 0
    }
}

/// Records a ski run: motion + GPS + turn segmentation.
@Observable
final class RunRecorder {
    /// One recorder for the whole app: a `TabView` may tear the Record tab down
    /// and rebuild it, and a per-view recorder would silently drop the run.
    static let shared = RunRecorder()

    /// Throttled snapshot for the recording HUD. Publishing at ~5 Hz keeps
    /// SwiftUI from re-rendering at the 12–25 Hz sample rate.
    struct Live {
        var turns = 0
        var speedKph = 0.0
        var maxEdge = 0.0
        var avgEdge = 0.0
        var distanceMeters = 0.0
        var verticalMeters = 0.0
    }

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
    private(set) var live = Live()

    // Replay capture
    private var trackPoints: [TrackPoint] = []
    private var motionLog: [MotionPoint] = []
    private var runStart = Date()
    /// Last logged time per side. A single shared gate lets a rapid bud
    /// handover starve one boot out of the replay log entirely.
    private var lastLoggedMotionT: [BootSide: Double] = [:]
    private let motionLogCap = 60000 // ~1.7 h at 10 Hz from one streaming bud

    // Live edge accumulation
    private var edgeSum: Double = 0
    private var edgeCount: Int = 0
    private var maxEdgeSeen: Double = 0
    private var currentCourse: Double?
    private var lastLivePublish = Date.distantPast
    /// Wall-clock time of the last accepted location fix, so speed and course
    /// can expire instead of staying frozen after GPS stops updating.
    private var lastLocationDate: Date?

    init() { detector = TurnDetector(motion: motion) }

    func start() {
        let r = Run()
        run = r
        turnCount = 0
        currentSpeedMps = 0
        distanceMeters = 0
        verticalDropMeters = 0
        lastLocation = nil
        runStart = Date()
        trackPoints = []
        motionLog = []
        lastLoggedMotionT = [:]
        currentCourse = nil
        lastLocationDate = nil
        edgeSum = 0
        edgeCount = 0
        maxEdgeSeen = 0
        live = Live()
        detector.reset()
        isRecording = true

        motion.clearSamples()
        motion.autoZeroEnabled = true
        motion.setSampleHandler(owner: "recorder") { [weak self] sample in
            guard let self, let r = self.run else { return }

            if let turn = self.detector.feed(sample: sample,
                                             moving: self.isMoving(sample),
                                             course: self.freshCourse()) {
                r.turns.append(turn)
                self.turnCount = r.turns.count
                self.publishLive(force: true)
            }

            // Live edge stats: only count samples that are actually on edge —
            // averaging in standing/upright zeros makes "avg edge" meaningless.
            let edge = abs(self.motion.edgeAngleDegrees(sample))
            if edge > 4 {
                self.edgeSum += edge
                self.edgeCount += 1
            }
            self.maxEdgeSeen = max(self.maxEdgeSeen, edge)

            // Decimated baseline-relative motion log for the 3D replay.
            let t = Date().timeIntervalSince(self.runStart)
            let last = self.lastLoggedMotionT[sample.side] ?? -Double.greatestFiniteMagnitude
            if t - last >= 0.1,
               self.motionLog.count < self.motionLogCap,
               sample.side != .unknown,
               let baseline = self.motion.baselines[sample.side] {
                self.lastLoggedMotionT[sample.side] = t
                let rel = SkiMetrics.relativeAttitude(current: sample.quat, baseline: baseline.quat)
                let side: Int = sample.side == .left ? 0 : 1
                let angles = SkiMetrics.relativeAngles(
                    roll: sample.roll, pitch: sample.pitch, yaw: sample.yaw,
                    baselineRoll: baseline.roll, baselinePitch: baseline.pitch,
                    baselineYaw: baseline.yaw
                )
                self.motionLog.append(MotionPoint(t: t, side: side, quat: rel,
                                                  rollDeg: angles.edge,
                                                  pitchDeg: angles.pitch,
                                                  yawDeg: angles.yaw))
            }

            self.publishLive()
        }

        locationDelegate = LocationDelegate { [weak self] loc in
            guard let self else { return }
            self.lastLocationDate = Date()
            self.currentSpeedMps = max(0, loc.speed)
            self.currentCourse = loc.course >= 0 ? loc.course : nil
            if let r = self.run {
                if loc.speed >= 0 {
                    r.maxSpeedMps = max(r.maxSpeedMps, loc.speed)
                }
                if let prev = self.lastLocation {
                    let step = loc.distance(from: prev)
                    // Reject GPS teleports (bad fix / cached point) so distance
                    // and vertical drop can't jump by kilometres.
                    let maxStep = max(60.0, abs(loc.timestamp.timeIntervalSince(prev.timestamp)) * 45.0)
                    if step <= maxStep {
                        self.distanceMeters += step
                        let drop = prev.altitude - loc.altitude
                        if drop > 0 { self.verticalDropMeters += drop }
                    }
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
            self.publishLive()
        }
        locationManager.delegate = locationDelegate
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
        // Only enable background updates when Always is granted — setting this
        // without the entitlement/background mode crashes the app.
        if locationManager.authorizationStatus == .authorizedAlways {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        } else if locationManager.authorizationStatus == .authorizedWhenInUse {
            locationManager.requestAlwaysAuthorization()
        }
        locationManager.startUpdatingLocation()

        motion.start()
        publishLive(force: true)
    }

    func stop() -> Run? {
        motion.stop()
        motion.autoZeroEnabled = false
        locationManager.stopUpdatingLocation()
        isRecording = false
        if let r = run {
            r.endedAt = .now
            r.turnCount = r.turns.count
            r.trackData = trackPoints.isEmpty ? nil : try? JSONEncoder().encode(trackPoints)
            r.motionLogData = motionLog.isEmpty ? nil : try? JSONEncoder().encode(motionLog)
            r.distanceMeters = distanceMeters
            r.verticalDropMeters = verticalDropMeters

            let peaks = r.turns.map { max($0.maxEdgeAngleLeftDeg, $0.maxEdgeAngleRightDeg) }
            r.avgEdgeAngleDeg = edgeCount > 0
                ? edgeSum / Double(edgeCount)
                : (peaks.isEmpty ? 0 : peaks.reduce(0, +) / Double(peaks.count))
            r.maxEdgeAngleDeg = max(peaks.max() ?? 0, maxEdgeSeen)
            r.maxGForce = r.turns.map { $0.peakGForce }.max() ?? 0
            if !r.turns.isEmpty {
                // Symmetry of left vs right *turns* (edge peak per direction).
                // With one AirPod streaming, per-boot symmetry is unknowable,
                // but turn-to-turn symmetry is still meaningful.
                let leftTurnPeaks = r.turns.filter { $0.side == "L" }
                    .map { max($0.maxEdgeAngleLeftDeg, $0.maxEdgeAngleRightDeg) }
                let rightTurnPeaks = r.turns.filter { $0.side == "R" }
                    .map { max($0.maxEdgeAngleLeftDeg, $0.maxEdgeAngleRightDeg) }
                r.edgeSimilarity = SkiMetrics.edgeSimilarity(lefts: leftTurnPeaks, rights: rightTurnPeaks)
            }
        }
        let finished = run
        run = nil
        motion.clearSampleHandler(owner: "recorder")
        live = Live()
        return finished
    }

    /// GPS course is only trustworthy while fresh and while actually moving.
    /// A stale heading (lift, break, lost fix) otherwise corrupts turn L/R.
    private func freshCourse() -> Double? {
        guard let d = lastLocationDate else { return nil }
        let age = Date().timeIntervalSince(d)
        guard age < 2.5, currentSpeedMps > 0.5 else { return nil }
        return currentCourse
    }

    /// Prefer a fresh GPS speed; fall back to the bud's rotation rate so turns
    /// still register when location is unavailable or before the first fix.
    private func isMoving(_ sample: BootSample) -> Bool {
        if let d = lastLocationDate, Date().timeIntervalSince(d) < 2.5 {
            return currentSpeedMps > 2.0
        }
        // ~20 °/s of boot rotation is already a committed turn, but too little
        // to be triggered by standing still or riding a lift.
        return sample.rotationRateMagnitude > 0.35
    }

    /// Publishes the recording HUD at most ~10 Hz so turn/speed stats keep up
    /// with the motion stream instead of looking frozen.
    private func publishLive(force: Bool = false) {
        let now = Date()
        if !force, now.timeIntervalSince(lastLivePublish) < 0.1 { return }
        lastLivePublish = now
        // Expire speed/course if location updates have stalled.
        if let d = lastLocationDate, now.timeIntervalSince(d) > 2.5 {
            currentSpeedMps = 0
            currentCourse = nil
        }
        live = Live(
            turns: turnCount,
            speedKph: currentSpeedMps * 3.6,
            maxEdge: maxEdgeSeen,
            avgEdge: edgeCount > 0 ? edgeSum / Double(edgeCount) : 0,
            distanceMeters: distanceMeters,
            verticalMeters: verticalDropMeters
        )
    }
}

private final class LocationDelegate: NSObject, CLLocationManagerDelegate {
    let onLocation: (CLLocation) -> Void
    init(onLocation: @escaping (CLLocation) -> Void) { self.onLocation = onLocation }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Drop invalid / wildly inaccurate / stale cached fixes; they otherwise
        // inflate distance and vertical drop and teleport the replay track.
        guard let l = locations.last,
              l.horizontalAccuracy >= 0,
              l.horizontalAccuracy <= 60,
              abs(l.timestamp.timeIntervalSinceNow) < 10 else { return }
        onLocation(l)
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways:
            // Safe because Info.plist declares UIBackgroundModes = location.
            // Without this, a run started while permission was still
            // "When In Use" stops recording when the screen locks.
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
            manager.startUpdatingLocation()
        default:
            break
        }
    }
}
