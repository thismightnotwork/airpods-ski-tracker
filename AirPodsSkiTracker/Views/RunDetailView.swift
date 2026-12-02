import SwiftUI
import Charts

struct RunDetailView: View {
    let run: Run

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if run.trackData != nil {
                    NavigationLink(destination: RunReplayView(run: run)) {
                        Label("3D Replay", systemImage: "play.rectangle.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                summaryGrid
                edgeChart
                turnTable
            }
            .padding()
        }
        .navigationTitle(run.startedAt.formatted(date: .abbreviated, time: .shortened))
    }

    private var summaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            statCard("Turns", "\(run.turnCount)")
            statCard("Max Edge", "\(Int(run.maxEdgeAngleDeg))°")
            statCard("Avg Edge", "\(Int(run.avgEdgeAngleDeg))°")
            statCard("Max G", String(format: "%.2fg", run.maxGForce))
            statCard("Edge Similarity", String(format: "%.0f%%", run.edgeSimilarity * 100))
            statCard("Duration", durationString)
        }
    }

    private func statCard(_ title: String, _ value: String) -> some View {
        VStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3).bold()
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var edgeChart: some View {
        Chart(run.turns) { turn in
            BarMark(
                x: .value("Turn", turn.index),
                y: .value("Edge °", max(turn.maxEdgeAngleLeftDeg, turn.maxEdgeAngleRightDeg))
            )
            .foregroundStyle(turn.side == "L" ? Color.blue : Color.orange)
        }
        .frame(height: 200)
    }

    private var turnTable: some View {
        VStack(alignment: .leading) {
            Text("Turns").font(.headline)
            ForEach(run.turns) { turn in
                HStack {
                    Text("#\(turn.index + 1)").frame(width: 30)
                    Text(turn.side)
                    Spacer()
                    Text("L \(Int(turn.maxEdgeAngleLeftDeg))°").font(.caption)
                    Text("R \(Int(turn.maxEdgeAngleRightDeg))°").font(.caption)
                    Text(String(format: "%.2fg", turn.peakGForce)).font(.caption)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var durationString: String {
        guard let end = run.endedAt else { return "—" }
        let s = Int(end.timeIntervalSince(run.startedAt))
        return "\(s / 60):\(String(format: "%02d", s % 60))"
    }
}
