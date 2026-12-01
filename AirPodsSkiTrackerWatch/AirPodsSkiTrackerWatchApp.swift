import SwiftUI

@main
struct AirPodsSkiTrackerWatchApp: App {
    var body: some Scene {
        WindowGroup {
            WatchRecordingView()
        }
    }
}

struct WatchRecordingView: View {
    @State private var turns = 0
    @State private var running = false

    var body: some View {
        VStack(spacing: 8) {
            Text(running ? "Recording" : "Ready")
                .font(.headline)
            Text("\(turns)")
                .font(.system(size: 48, weight: .bold, design: .rounded))
            Text("turns")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(running ? "Stop" : "Start") {
                running.toggle()
                // TODO: sync with phone via WatchConnectivity
            }
            .buttonStyle(.borderedProminent)
            .tint(running ? .red : .green)
        }
    }
}
