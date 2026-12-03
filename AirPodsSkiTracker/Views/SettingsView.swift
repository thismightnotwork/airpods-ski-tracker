import SwiftUI

struct SettingsView: View {
    @State private var motion = MotionManager.shared
    @AppStorage("calibrationDone") private var calibrationDone = false

    private var calibrated: Bool { !motion.baselines.isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        calibrationCard
                        setupCard
                        diagnosticsCard
                        aboutCard
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Settings")
            .onAppear { calibrationDone = calibrated }
        }
    }

    // MARK: Calibration

    private var calibrationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "scope")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.ice)
                    Text("Calibration")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    HStack(spacing: 5) {
                        Circle()
                            .fill(calibrated ? Theme.mint : Theme.tertiaryText)
                            .frame(width: 7, height: 7)
                        Text(calibrated ? "Saved" : "None")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(calibrated ? Theme.mint : Theme.secondaryText)
                    }
                }

                HStack(spacing: 10) {
                    sideStatus(.left)
                    sideStatus(.right)
                }

                Text(calibrated
                     ? "Neutral stance is locked in. Recalibrate whenever you remount the AirPods or change boots."
                     : "No neutral stance yet. Run Calibrate & Record on flat ground with both boots straight.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if calibrated {
                    Button(role: .destructive) {
                        motion.resetCalibration()
                        calibrationDone = false
                    } label: {
                        Label("Reset calibration", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.danger)
                }
            }
        }
    }

    private func sideStatus(_ side: BootSide) -> some View {
        let hasBaseline = motion.baselines[side] != nil
        let tint = Theme.sideTint(side)
        return HStack(spacing: 6) {
            Image(systemName: hasBaseline ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hasBaseline ? tint : Theme.tertiaryText)
            Text(side == .left ? "Left boot" : "Right boot")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hasBaseline ? .white : Theme.secondaryText)
            Spacer(minLength: 0)
        }
    }

    // MARK: Setup

    private var setupCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("AirPods setup", icon: "airpodspro")

                step(1, "Connect AirPods 4 to this iPhone.")
                step(2, "Settings → Bluetooth → (i) → turn OFF “Automatic Ear Detection”. AirPods motion only streams while they are in your ears or moving on the boots.")
                step(3, "Mount one AirPod on each boot strap in a waterproof pouch. Keep the charging case lid closed while skiing.")
                step(4, "Calibrate on flat ground before each session, then start the run.")
            }
        }
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.night)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Theme.ice))
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: Diagnostics

    private var diagnosticsCard: some View {
        Card(padding: 0) {
            NavigationLink {
                ValidationView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.ember)
                        .frame(width: 34, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Theme.ember.opacity(0.14))
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sensor diagnostics")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Live roll chart and raw CSV export")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .padding(14)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: About

    private var aboutCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("About", icon: "info.circle")
                Text("EdgePods v1.0")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Edge angles are estimates relative to gravity and zeroed during calibration. AirPods stream motion from one bud at a time — drop the silent bud in its case for a few seconds to hand the stream over.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sectionTitle(_ text: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.ice)
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}
