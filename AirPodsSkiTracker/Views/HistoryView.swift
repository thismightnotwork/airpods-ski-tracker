import SwiftUI
import SwiftData

struct HistoryView: View {
    @Query(sort: \Run.startedAt, order: .reverse) private var runs: [Run]

    var body: some View {
        NavigationStack {
            List {
                ForEach(runs) { run in
                    NavigationLink(destination: RunDetailView(run: run)) {
                        VStack(alignment: .leading) {
                            Text(run.startedAt, style: .date)
                                .font(.headline)
                            Text("\(run.turnCount) turns · max edge \(Int(run.maxEdgeAngleDeg))° · \(String(format: "%.1f", run.maxGForce))g")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("History")
            .overlay {
                if runs.isEmpty {
                    ContentUnavailableView("No runs yet", systemImage: "figure.skiing.downhill", description: Text("Record your first run."))
                }
            }
        }
    }
}
