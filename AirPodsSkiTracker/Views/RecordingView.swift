import SwiftUI
import SwiftData

struct RecordingView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var recorder = RunRecorder.shared
    @State private var motion = MotionManager.shared
    @State private var showCalibration = false
    @State private var showSaved = false

    private var isRecording: Bool { recorder.isRecording }
    private var calibrated: Bool { !motion.baselines.isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        header
                        if let hint = swapHint {
                            swapBanner(hint)
                        }
                        hero
                        angles
                        metrics
                        footer
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                }
            }
            .safeAreaInset(edge: .bottom) { controls }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { brand }
            }
            .task {
                motion.startIfNeeded()
            }
            .onDisappear {
                if !recorder.isRecording {
                    motion.stop()
                }
            }
            .sheet(isPresented: $showCalibration) {
                CalibrationView(
                    motion: motion,
                    onComplete: { samples in
                        motion.calibrate(samples: samples)
                        showCalibration = false
                        recorder.start()
                    },
                    onCancel: {
                        motion.clearSampleHandler(owner: "calibration")
                        showCalibration = false
                    }
                )
                .interactiveDismissDisabled(true)
                .presentationDragIndicator(.hidden)
            }
            .overlay(alignment: .top) {
                if showSaved { savedToast }
            }
        }
    }

    // MARK: Header

    private var brand: some View {
        HStack(spacing: 6) {
            Image(systemName: "figure.skiing.downhill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.ice)
            Text("EdgePods")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            BudPill(side: .left, live: motion.hud.leftLive, seen: motion.hud.leftSeen)
            BudPill(side: .right, live: motion.hud.rightLive, seen: motion.hud.rightSeen)
        }
        .padding(.top, 2)
    }

    private var statusColor: Color {
        if motion.hud.receiving { return Theme.mint }
        if motion.isAvailable { return .yellow }
        return Theme.danger
    }

    private var statusText: String {
        if motion.hud.receiving { return "Receiving motion data" }
        if motion.isConnected { return "AirPods connected" }
        if motion.isAvailable { return "Waiting for AirPods motion…" }
        return "AirPods not connected"
    }

    /// Shown when one bud has never streamed this session: the user needs to
    /// trigger a bud handover manually (drop it in the case, take it back out).
    private var swapHint: String? {
        guard isRecording, let run = recorder.currentRun else { return nil }
        guard Date().timeIntervalSince(run.startedAt) > 10 else { return nil }
        if motion.hud.leftSeen && !motion.hud.rightSeen {
            return "Only the LEFT bud is streaming. Drop the RIGHT bud in its case for ~3 s, then take it back out to hand the stream over."
        }
        if motion.hud.rightSeen && !motion.hud.leftSeen {
            return "Only the RIGHT bud is streaming. Drop the LEFT bud in its case for ~3 s, then take it back out to hand the stream over."
        }
        return nil
    }

    private func swapBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.ember)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.ember.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.ember.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: 3D hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Boot3DView(motion: motion)
                .frame(height: 290)
                .frame(maxWidth: .infinity)

            LinearGradient(
                colors: [.clear, Theme.night.opacity(0.88)],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isRecording ? "LIVE BOOT FORM" : "BOOT FORM")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(Theme.ice)
                    Text("Viewed from behind the skier")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                if isRecording {
                    HStack(spacing: 5) {
                        Circle().fill(Theme.danger).frame(width: 7, height: 7)
                        Text("REC")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.danger)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.danger.opacity(0.14)))
                }
            }
            .padding(14)
        }
        .frame(height: 290)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Theme.card.opacity(0.75))
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        )
        .overlay {
            if !motion.isAvailable {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Theme.night.opacity(0.78))
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "airpodspro")
                                .font(.system(size: 28))
                                .foregroundStyle(Theme.secondaryText)
                            Text("Waiting for AirPods")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
            }
        }
    }

    // MARK: Angles + metrics

    private var angles: some View {
        HStack(spacing: 10) {
            AngleCard(
                side: .left,
                degrees: motion.hud.leftAngle,
                estimated: motion.hud.leftEstimated,
                live: motion.hud.leftLive,
                calibrated: motion.baselines[.left] != nil,
                pitchDegrees: motion.hud.leftPitch,
                yawDegrees: motion.hud.leftYaw
            )
            AngleCard(
                side: .right,
                degrees: motion.hud.rightAngle,
                estimated: motion.hud.rightEstimated,
                live: motion.hud.rightLive,
                calibrated: motion.baselines[.right] != nil,
                pitchDegrees: motion.hud.rightPitch,
                yawDegrees: motion.hud.rightYaw
            )
        }
    }

    private var metrics: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
            spacing: 10
        ) {
            MetricTile(title: "Turns", value: "\(recorder.live.turns)", accent: Theme.ice)
            MetricTile(title: "Speed", value: String(format: "%.0f", recorder.live.speedKph), unit: "km/h")
            MetricTile(title: "Max edge", value: String(format: "%.0f", recorder.live.maxEdge), unit: "°", accent: Theme.ember)
            MetricTile(title: "Vertical", value: String(format: "%.0f", recorder.live.verticalMeters), unit: "m")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(isRecording ? "Tracking your run" : "Ready to drop in")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text(footerDetail)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
    }

    private var footerDetail: String {
        if isRecording {
            return "Keep the phone on you. Stop & Save is always pinned at the bottom of the screen."
        }
        if !motion.baselines.isEmpty {
            return "Neutral stance saved. Start a run whenever you're ready, or recalibrate if you remounted the AirPods."
        }
        return "Calibrate on flat ground with both boots straight, then start your run."
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 8) {
            if isRecording {
                Button(role: .destructive) {
                    stopAndSave()
                } label: {
                    Label("Stop & Save", systemImage: "stop.fill")
                }
                .buttonStyle(FilledButtonStyle(tint: Theme.danger, foreground: .white))
            } else {
                Button {
                    if calibrated {
                        recorder.start()
                    } else {
                        showCalibration = true
                    }
                } label: {
                    Label(calibrated ? "Start run" : "Calibrate & Record",
                          systemImage: calibrated ? "play.fill" : "scope")
                }
                .buttonStyle(FilledButtonStyle(tint: Theme.ice))

                if calibrated {
                    Button("Recalibrate") {
                        showCalibration = true
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(
            Theme.night.opacity(0.96)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 1)
                }
        )
    }

    private func stopAndSave() {
        if let finished = recorder.stop() {
            modelContext.insert(finished)
            try? modelContext.save()
        }
        withAnimation(.easeOut(duration: 0.25)) { showSaved = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeIn(duration: 0.25)) { showSaved = false }
        }
    }

    private var savedToast: some View {
        Label("Run saved to History", systemImage: "checkmark.circle.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Capsule().fill(Theme.mint.opacity(0.18)))
            .overlay(Capsule().strokeBorder(Theme.mint.opacity(0.40), lineWidth: 1))
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Calibration

/// Three-second neutral capture. Collects every sample into a reference-type
/// buffer so the 12–25 Hz stream never re-renders SwiftUI; the visible tiles
/// refresh at 4 Hz from that buffer.
struct CalibrationView: View {
    let motion: MotionManager
    let onComplete: ([BootSample]) -> Void
    let onCancel: () -> Void

    @State private var buffer = CalibrationBuffer()
    @State private var leftAngle: Double?
    @State private var rightAngle: Double?
    @State private var progress: Double = 0
    @State private var waiting = false
    @State private var finished = false
    @State private var elapsed: Double = 0
    @State private var timer: Timer? = nil

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    Text("Calibrate")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Stand flat with both boots straight.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.top, 28)

                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 8)
                        .frame(width: 150, height: 150)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(Theme.ice, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 150, height: 150)
                    VStack(spacing: 2) {
                        if waiting {
                            Text("Waiting")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Theme.ember)
                            Text("for both buds")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.secondaryText)
                        } else {
                            Text("\(remaining)")
                                .font(.system(size: 54, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text("hold still")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }

                HStack(spacing: 10) {
                    calibrationTile(.left, angle: leftAngle)
                    calibrationTile(.right, angle: rightAngle)
                }

                if waiting {
                    VStack(spacing: 10) {
                        Text("One bud hasn't streamed yet. Drop it in its case for ~3 seconds, then take it back out to hand the stream over.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ember)
                            .multilineTextAlignment(.center)
                        if !buffer.samples.isEmpty {
                            Button("Start anyway") { finish() }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.ice)
                        }
                    }
                    .padding(.horizontal, 8)
                } else {
                    Text("The mount angle is captured and zeroed out. Both tiles should read near 0°.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }

                Spacer(minLength: 0)

                Button("Cancel") { cancel() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .onAppear(perform: begin)
        .onDisappear {
            timer?.invalidate()
            timer = nil
        }
    }

    private var remaining: Int {
        max(0, 3 - Int(progress * 3 + 0.001))
    }

    private func calibrationTile(_ side: BootSide, angle: Double?) -> some View {
        let tint = Theme.sideTint(side)
        let hasSamples = buffer.samples.contains { $0.side == side }
        return VStack(spacing: 6) {
            Text(side == .left ? "LEFT" : "RIGHT")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.secondaryText)
            Text(angle.map { String(format: "%+.0f°", $0) } ?? "—")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(hasSamples ? tint : Theme.tertiaryText)
            Text(hasSamples ? "zeroing" : "waiting")
                .font(.system(size: 10))
                .foregroundStyle(Theme.tertiaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
    }

    private func begin() {
        buffer = CalibrationBuffer()
        leftAngle = nil
        rightAngle = nil
        progress = 0
        elapsed = 0
        waiting = false
        finished = false

        motion.setSampleHandler(owner: "calibration") { sample in
            buffer.add(sample)
        }
        motion.startIfNeeded()

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { t in
            guard !finished else {
                t.invalidate()
                return
            }
            elapsed = min(elapsed + 0.25, 3.0)
            progress = elapsed / 3.0
            refreshTiles()
            if elapsed >= 3.0 {
                // Auto-finish once both sides have streamed; otherwise wait
                // (the tiles keep refreshing and "Start anyway" stays available).
                if missingSide == nil {
                    finish()
                } else {
                    waiting = true
                }
            }
        }
    }

    private func refreshTiles() {
        leftAngle = liveAngle(.left)
        rightAngle = liveAngle(.right)
    }

    /// Current roll relative to the running neutral mean for this side — the
    /// same computation `motion.calibrate` will lock in as the baseline.
    private func liveAngle(_ side: BootSide) -> Double? {
        let sideSamples = buffer.samples.filter { $0.side == side }
        guard let last = sideSamples.last, sideSamples.count >= 3 else { return nil }
        let mean = sideSamples.reduce(0.0) { $0 + $1.roll } / Double(sideSamples.count)
        return (last.roll - mean) * 180.0 / .pi
    }

    private var missingSide: BootSide? {
        let hasLeft = buffer.samples.contains { $0.side == .left }
        let hasRight = buffer.samples.contains { $0.side == .right }
        if hasLeft && !hasRight { return .right }
        if hasRight && !hasLeft { return .left }
        return nil
    }

    private func finish() {
        guard !finished else { return }
        let samples = buffer.samples
        if samples.isEmpty {
            // Nothing captured yet (motion not available or buds asleep) —
            // keep the timer alive so a late stream can still calibrate.
            waiting = true
            return
        }
        finished = true
        timer?.invalidate()
        timer = nil
        onComplete(samples)
    }

    private func cancel() {
        finished = true
        timer?.invalidate()
        timer = nil
        onCancel()
    }
}

/// Reference-type sample buffer so high-rate samples don't touch SwiftUI state.
private final class CalibrationBuffer {
    private(set) var samples: [BootSample] = []

    func add(_ sample: BootSample) {
        samples.append(sample)
        if samples.count > 900 {
            samples.removeFirst(samples.count - 450)
        }
    }
}
