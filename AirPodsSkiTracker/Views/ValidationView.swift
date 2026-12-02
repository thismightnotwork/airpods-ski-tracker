import SwiftUI
import Charts

struct ValidationView: View {
    @State private var motion = MotionManager.shared
    @State private var logger = SensorLogger.shared
    @State private var isLogging = false
    @State private var recent: [BootSample] = []
    @State private var exportURL: URL?
    /// Throttle box: the chart re-renders at most ~4 Hz even though samples
    /// arrive at 12–25 Hz.
    @State private var uiGate = UIThrottle()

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
        NavigationStack {
            VStack(spacing: 16) {
                connectionStatus

                VStack(spacing: 8) {
                    Text(isLogging ? "Logging raw motion…" : "Ready to log")
                        .font(.title2).bold()
                    Text("\(logger.sampleCount) samples captured")
                        .foregroundStyle(.secondary)
                    if let url = logger.fileURL {
                        Text(url.lastPathComponent)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                // Live roll per side
                Chart(Array(recent.suffix(120)), id: \.timestamp) { s in
                    LineMark(
                        x: .value("t", s.timestamp),
                        y: .value("roll (deg)", s.roll * 180 / .pi)
                    )
                    .foregroundStyle(s.side == .left ? Color.blue : Color.orange)
                }
                .frame(height: 200)

                Spacer()

                Button {
                    if isLogging { stopLogging() } else { startLogging() }
                } label: {
                    Label(isLogging ? "Stop & Save CSV" : "Start Logging", systemImage: isLogging ? "stop.circle" : "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isLogging ? .red : .blue)
                .controlSize(.large)

                if let url = exportURL {
                    ShareLink(item: url) {
                        Label("Share CSV", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .padding()
            .navigationTitle("Sensor Validation")
            .task {
                motion.startIfNeeded()
            }
            .onDisappear {
                if !isLogging {
                    motion.stop()
                }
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

    private func startLogging() {
        motion.clearSamples()
        recent = []
        if let url = logger.start() {
            exportURL = url
        }
        motion.onRawMotion = { m in logger.log(m) }
        motion.onSample = { s in
            guard uiGate.allow() else { return }
            recent.append(s)
            if recent.count > 500 { recent.removeFirst(recent.count - 500) }
        }
        motion.start()
        isLogging = true
    }

    private func stopLogging() {
        isLogging = false
        motion.stop()
        motion.onRawMotion = nil
        motion.onSample = nil
        exportURL = logger.stop()
    }
}