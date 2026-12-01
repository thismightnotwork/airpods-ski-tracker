import SwiftUI

struct SettingsView: View {
    @AppStorage("calibrationDone") private var calibrationDone = false

    var body: some View {
        NavigationStack {
            Form {
                Section("AirPods setup") {
                    Text("1. Connect AirPods 4 to this iPhone.")
                    Text("2. Settings → Bluetooth → (i) next to your AirPods → turn OFF 'Automatic Ear Detection'.")
                    Text("3. Mount one AirPod on each boot strap using a waterproof pouch. Keep the lid/charging case closed while skiing.")
                    Text("4. Run 'Calibrate' on flat ground before each session.")
                }
                Section("Permissions") {
                    Text("Motion & Location are required. Grant in Settings if prompted.")
                    Text("Tip: use the Validate tab to capture a raw sensor CSV before your first ski day.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("About") {
                    Text("AirPods Ski Tracker v1.0 — record & review. Edge angles are estimates relative to gravity; slope correction uses GPS + barometric altitude.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }
}
