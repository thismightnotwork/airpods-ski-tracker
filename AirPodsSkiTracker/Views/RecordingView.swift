import SwiftUI
import SwiftData

struct RecordingView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var recorder = RunRecorder()
    @State private var motion = MotionManager.shared
    @State private var calibrationSamples: [BootSample] = []
    @State private var isCalibrating = false
    @State private var calibrationCountdown = 3
    @State private var calibrationTimer: Timer?

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                connectionStatus

                if isCalibrating {
                    calibrationView
                } else {
                    statsView
                }

                Spacer()

                controlButtons
            }
            .padding()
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
            Text(motion.isAvailable ? "Motion OK" : "Motion unavailable")
                .font(.caption)
                .foregroundStyle(motion.isAvailable ? .green : .red)
        }
    }

    private var statusColor: Color {
        if motion.isReceiving { return .green }
        if motion.isAvailable { return .yellow }
        return .red
    }

    private var statusText: String {
        if motion.isReceiving { return "Receiving motion data" }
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
        HStack(spacing: 24) {
            bootAngleView(side: .left, label: "Left boot")
            bootAngleView(side: .right, label: "Right boot")
        }
    }

    private func bootAngleView(side: BootSide, label: String) -> some View {
        let last = motion.samples.last(where: { $0.side == side })
        let angle = last.map { motion.edgeAngleDegrees($0) } ?? 0
        return VStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(String(format: "%.0f°", angle))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(abs(angle) > 45 ? .orange : .primary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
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
            Text("\(calibrationCountdown)")
                .font(.system(size: 64, weight: .bold, design: .rounded))
            Text("Capturing baseline roll for both boots...")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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
        calibrationSamples = []
        calibrationCountdown = 3
        motion.startIfNeeded()
        // Collect samples during countdown (recorder re-assigns onSample in start()).
        motion.onSample = { sample in
            calibrationSamples.append(sample)
        }
        calibrationTimer?.invalidate()
        calibrationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            calibrationCountdown -= 1
            if calibrationCountdown <= 0 {
                timer.invalidate()
                calibrationTimer = nil
                motion.calibrate(samples: calibrationSamples)
                isCalibrating = false
                calibrationSamples = []
                recorder.start()
            }
        }
    }
}