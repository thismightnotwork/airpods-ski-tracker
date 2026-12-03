import SwiftUI
import Charts

/// Phase 0 diagnostics: live roll per boot and raw CSV export. Presented from
/// Settings, so it deliberately does not own a NavigationStack. It also never
/// stops `MotionManager` on exit: a recording may be running in the background.
struct ValidationView: View {
    @State private var motion = MotionManager.shared
    @State private var logger = SensorLogger.shared
    @State private var isLogging = false
    @State private var recent: [BootSample] = []
    @State private var exportURL: URL?
    /// Throttle box: the chart re-renders at most ~4 Hz even though samples
    /// arrive at 12–25 Hz.
    @State private var uiGate = UIThrottle()
    /// The sample handler (and its owner) that was installed before logging
    /// started — usually the active recording — restored when logging stops.
    @State private var previousSampleHandler: ((BootSample) -> Void)? = nil
    @State private var previousSampleOwner: String? = nil

    final class UIThrottle {
        var last = Date.distantPast
        func allow(_ interval: TimeInterval = 0.25) -> Bool {
            let now = Date()
            guard now.timeIntervalSince(last) >= interval else { return false }
            last = now
            return true
        }
    }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(spacing: 14) {
                    statusCard
                    loggingCard
                    chartCard
                    actions
                }
                .padding(16)
            }
        }
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            motion.startIfNeeded()
        }
        .onDisappear {
            if isLogging { stopLogging() }
        }
    }

    private var statusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(statusText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Text(motion.isAvailable ? "Motion OK" : "Motion unavailable")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(motion.isAvailable ? Theme.mint : Theme.danger)
                }

                HStack(spacing: 10) {
                    budPill(.left)
                    budPill(.right)
                    Spacer()
                }
            }
        }
    }

    private var loggingCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text(isLogging ? "Logging raw motion…" : "Ready to log")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(logger.sampleCount) samples captured")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                if let url = logger.fileURL {
                    Text(url.lastPathComponent)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
            }
        }
    }

    private var chartCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Live roll")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    legendDot(Theme.left, "Left")
                    legendDot(Theme.right, "Right")
                }
                Chart(Array(recent.suffix(120)), id: \.timestamp) { s in
                    LineMark(
                        x: .value("t", s.timestamp),
                        y: .value("roll (deg)", s.roll * 180 / .pi)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(s.side == .left ? Theme.left : Theme.right)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) {
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                        AxisValueLabel().foregroundStyle(Theme.tertiaryText)
                    }
                }
                .chartXAxis {
                    AxisMarks {
                        AxisValueLabel().foregroundStyle(Theme.tertiaryText)
                    }
                }
                .frame(height: 210)
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                if isLogging { stopLogging() } else { startLogging() }
            } label: {
                Label(isLogging ? "Stop & Save CSV" : "Start Logging",
                      systemImage: isLogging ? "stop.fill" : "record.circle")
            }
            .buttonStyle(FilledButtonStyle(tint: isLogging ? Theme.danger : Theme.ice,
                                           foreground: isLogging ? .white : Theme.night))

            if let url = exportURL {
                ShareLink(item: url) {
                    Label("Share CSV", systemImage: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.ice)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Theme.ice.opacity(0.35), lineWidth: 1)
                        )
                }
            }

            Text("Raw CoreMotion samples, one row per update. Use this to check that both buds stream and that the mount is stable before a ski day.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func budPill(_ side: BootSide) -> some View {
        let live = side == .left ? motion.hud.leftLive : motion.hud.rightLive
        let seen = side == .left ? motion.hud.leftSeen : motion.hud.rightSeen
        let color: Color = live ? Theme.mint : (seen ? Theme.secondaryText : Theme.tertiaryText)
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(side == .left ? "L bud" : "R bud")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(live ? Theme.mint : Theme.secondaryText)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.secondaryText)
        }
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

    private func startLogging() {
        recent = []
        guard logger.start() != nil else { return }
        exportURL = logger.fileURL
        isLogging = true

        // Chain onto any handler already installed (e.g. an active recording)
        // instead of clobbering it.
        let previous = motion.onSample
        previousSampleHandler = previous
        previousSampleOwner = motion.onSampleOwner
        motion.setSampleHandler(owner: "diagnostics") { s in
            previous?(s)
            guard uiGate.allow() else { return }
            recent.append(s)
            if recent.count > 500 { recent.removeFirst(recent.count - 500) }
        }
        motion.onRawMotion = { m in logger.log(m) }
        motion.start()
    }

    private func stopLogging() {
        isLogging = false
        motion.onRawMotion = nil
        motion.setSampleHandler(owner: previousSampleOwner ?? "diagnostics",
                                previousSampleHandler)
        previousSampleHandler = nil
        previousSampleOwner = nil
        exportURL = logger.stop()
    }
}
