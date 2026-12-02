import SwiftUI
import SwiftData

struct RecordingView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var recorder = RunRecorder()
    @State private var motion = MotionManager.shared
    @State private var calibrationSamples: [BootSample] = []
    @State private var isCalibrating = false
    @State private var waitingForBud = false
    @State private var calibrationCountdown = 3
    @State private var calibrationTimer: Timer?
    /// Bumped by the calibration timer so live calibration angles keep
    /// refreshing (1 Hz) even while waiting for the second bud to stream.
    @State private var calibrationTick = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Scrollable content — never pushes the controls off-screen.
                ScrollView {
                    VStack(spacing: 16) {
                        connectionStatus

                        if let hint = swapHint {
                            Text(hint)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                        }

                        if isCalibrating {
                            calibrationView
                        } else {
                            statsView
                        }
                    }
                    .padding()
                }

                // Pinned controls: Stop is ALWAYS visible and tappable.
                controlButtons
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
            .navigationTitle("EdgePods")
            .task {
                // Start the motion session on appear so connection callbacks
                // flow and the status reflects the AirPods immediately.
                motion.startIfNeeded()
            }
            .onDisappear {
                if !recorder.isRecording {
                    motion.stop()
                }
                calibrationTimer?.invalidate()
                calibrationTimer = nil
            }
        }
    }

    private var connectionStatus: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            budDot(side: .left, label: "L bud")
            budDot(side: .right, label: "R bud")
            Text(motion.isAvailable ? "Motion OK" : "Motion unavailable")
                .font(.caption)
                .foregroundStyle(motion.isAvailable ? .green : .red)
        }
    }

    /// Per-bud live indicator. AirPods stream motion from ONE bud at a time;
    /// the dot goes green only while that bud is actively delivering samples.
    private func budDot(side: BootSide, label: String) -> some View {
        let live = side == .left ? motion.hud.leftLive : motion.hud.rightLive
        return HStack(spacing: 4) {
            Circle()
                .fill(live ? Color.green : Color.gray.opacity(0.4))
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    /// Shown when one bud has never streamed this session: the user needs to
    /// trigger a bud handover manually (drop it in the case, take it back out).
    private var swapHint: String? {
        guard recorder.isRecording, let run = recorder.currentRun else { return nil }
        guard Date().timeIntervalSince(run.startedAt) > 10 else { return nil }
        let leftSeen = motion.hud.leftSeen
        let rightSeen = motion.hud.rightSeen
        if leftSeen && !rightSeen {
            return "Only the LEFT bud is streaming. Drop the RIGHT bud in its case for ~3 s, then take it back out to hand the stream over."
        }
        if rightSeen && !leftSeen {
            return "Only the RIGHT bud is streaming. Drop the LEFT bud in its case for ~3 s, then take it back out to hand the stream over."
        }
        return nil
    }

    /// The bud that hasn't delivered any samples yet during calibration, if any.
    private var calibrationMissingSide: BootSide? {
        let hasLeft = calibrationSamples.contains { $0.side == .left }
        let hasRight = calibrationSamples.contains { $0.side == .right }
        if hasLeft && !hasRight { return .right }
        if hasRight && !hasLeft { return .left }
        return nil
    }

    private var statusColor: Color {
        if motion.hud.receiving { return .green }
        if motion.isAvailable { return .yellow }
        return .red
    }

    private var statusText: String {
        if motion.hud.receiving { return "Receiving motion data" }
        if motion.isConnected { return "AirPods connected" }
        if motion.isAvailable { return "Waiting for AirPods motion…" }
        return "AirPods not connected"
    }

    private var statsView: some View {
        VStack(spacing: 16) {
            Text(recorder.isRecording ? "Recording..." : "Ready")
                .font(.title2).bold()

            HStack(spacing: 32) {
                statTile(title: "Turns", value: "\(recorder.turnCount)")
                statTile(title: "Speed", value: String(format: "%.1f", recorder.currentSpeedMps * 3.6) + " km/h")
            }

            if let run = recorder.currentRun {
                HStack(spacing: 32) {
                    statTile(title: "Avg Edge", value: String(format: "%.0f°", run.avgEdgeAngleDeg))
                    statTile(title: "Max Edge", value: String(format: "%.0f°", run.maxEdgeAngleDeg))
                }
            }

            // Live L/R edge angle
            liveEdgeAngles
        }
    }

    private var liveEdgeAngles: some View {
        VStack(spacing: 12) {
            Boot3DView(motion: motion)
                .frame(height: 240)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 24) {
                bootAngleView(side: .left, label: "Left boot")
                bootAngleView(side: .right, label: "Right boot")
            }
        }
    }

    private func bootAngleView(side: BootSide, label: String) -> some View {
        // Real angle when this bud streams; otherwise estimate from the other
        // boot (same roll plane). Display-only — metrics use measured data.
        // Values come from the throttled HUD (~4 Hz) so SwiftUI never
        // re-renders per motion sample.
        let isLeft = side == .left
        let angle = isLeft ? motion.hud.leftAngle : motion.hud.rightAngle
        let isEstimated = isLeft ? motion.hud.leftEstimated : motion.hud.rightEstimated
        let live = isLeft ? motion.hud.leftLive : motion.hud.rightLive
        let seen = isLeft ? motion.hud.leftSeen : motion.hud.rightSeen
        let shownLabel = isEstimated ? "\(label) (est.)" : label
        return VStack {
            Text(shownLabel)
                .font(.caption)
                .foregroundStyle(isEstimated ? .orange : .secondary)
            Text(String(format: "%.0f°", angle))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(abs(angle) > 45 ? .orange : (isEstimated ? Color.primary.opacity(0.5) : .primary))
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .opacity(live || seen ? 1.0 : 0.75)
    }

    private func statTile(title: String, value: String) -> some View {
        VStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3).bold()
        }
    }

    private var calibrationView: some View {
        VStack(spacing: 16) {
            Text("Calibration")
                .font(.title2).bold()
            Text("Stand neutral on flat ground.")
                .foregroundStyle(.secondary)
            if waitingForBud, let missing = calibrationMissingSide {
                Text("\(missing == .left ? "LEFT" : "RIGHT") bud hasn't streamed yet — drop it in its case for ~3 s and take it back out to hand the stream over.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                Button("Start anyway") {
                    finishCalibration()
                }
                .buttonStyle(.bordered)
            } else {
                Text("\(calibrationCountdown)")
                    .font(.system(size: 64, weight: .bold, design: .rounded))
            }

            // Live angles, self-adjusting: each tile shows the current roll
            // relative to the running neutral average, so both tiles should
            // settle near 0° before you start.
            HStack(spacing: 16) {
                calibrationAngleTile(.left, label: "Left boot")
                calibrationAngleTile(.right, label: "Right boot")
            }
            .id(calibrationTick)

            Text("Angles should settle near 0° before you start.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text("AirPods stream one bud at a time — both sides fill in as the stream switches.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func calibrationAngleTile(_ side: BootSide, label: String) -> some View {
        let angle = liveCalibrationAngle(side)
        return VStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(angle.map { String(format: "%.0f°", $0) } ?? "—")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle((angle.map { abs($0) } ?? 0) > 5 ? AnyShapeStyle(.orange) : AnyShapeStyle(.green))
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Current roll relative to the running neutral mean for this side —
    /// the same computation `motion.calibrate` will lock in as the baseline.
    private func liveCalibrationAngle(_ side: BootSide) -> Double? {
        let sideSamples = calibrationSamples.filter { $0.side == side }
        guard let last = sideSamples.last, !sideSamples.isEmpty else { return nil }
        let mean = sideSamples.reduce(0.0) { $0 + $1.roll } / Double(sideSamples.count)
        return (last.roll - mean) * 180.0 / .pi
    }

    private var controlButtons: some View {
        VStack(spacing: 12) {
            if !recorder.isRecording {
                Button {
                    startCalibration()
                } label: {
                    Label("Calibrate & Record", systemImage: "figure.skiing.downhill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button(role: .destructive) {
                    calibrationTimer?.invalidate()
                    calibrationTimer = nil
                    if let finished = recorder.stop() {
                        modelContext.insert(finished)
                        try? modelContext.save()
                    }
                } label: {
                    Label("Stop & Save", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
            }
        }
    }

    private func startCalibration() {
        isCalibrating = true
        waitingForBud = false
        calibrationSamples = []
        calibrationCountdown = 3
        motion.startIfNeeded()
        // Collect samples during countdown (recorder re-assigns onSample in start()).
        motion.onSample = { sample in
            calibrationSamples.append(sample)
            if calibrationSamples.count > 600 {
                calibrationSamples.removeFirst(calibrationSamples.count - 300)
            }
        }
        calibrationTimer?.invalidate()
        calibrationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            if calibrationCountdown > 0 {
                calibrationCountdown -= 1
                calibrationTick += 1
                return
            }
            // Countdown done: only finish when BOTH buds have delivered samples.
            if calibrationMissingSide == nil {
                timer.invalidate()
                calibrationTimer = nil
                finishCalibration()
            } else {
                waitingForBud = true // keep collecting; UI shows the case-trick hint
                calibrationTick += 1  // keep the live calibration angles refreshing
            }
        }
    }

    private func finishCalibration() {
        motion.calibrate(samples: calibrationSamples)
        isCalibrating = false
        waitingForBud = false
        calibrationSamples = []
        calibrationTimer?.invalidate()
        calibrationTimer = nil
        recorder.start()
    }
}