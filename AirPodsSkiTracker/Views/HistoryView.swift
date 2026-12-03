import SwiftUI
import SwiftData

struct HistoryView: View {
    @Query(sort: \Run.startedAt, order: .reverse) private var runs: [Run]
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                if runs.isEmpty {
                    ContentUnavailableView {
                        Label("No runs yet", systemImage: "figure.skiing.downhill")
                    } description: {
                        Text("Your recorded runs will appear here.")
                    } actions: {
                        Text("Head to the Record tab to get started.")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                } else {
                    List {
                        seasonSummary
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)

                        Section {
                            ForEach(runs) { run in
                                NavigationLink {
                                    RunDetailView(run: run)
                                } label: {
                                    RunRow(run: run)
                                }
                                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                            }
                            .onDelete(perform: deleteRuns)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("History")
        }
    }

    private var seasonSummary: some View {
        HStack(spacing: 0) {
            summaryStat("\(runs.count)", "Runs")
            divider
            summaryStat("\(runs.reduce(0) { $0 + $1.turnCount })", "Turns")
            divider
            summaryStat(String(format: "%.0f°", runs.map(\.maxEdgeAngleDeg).max() ?? 0), "Best edge")
        }
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: 1, height: 30)
    }

    private func summaryStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            MicroLabel(text: label)
        }
        .frame(maxWidth: .infinity)
    }

    private func deleteRuns(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(runs[index])
        }
        try? modelContext.save()
    }
}

struct RunRow: View {
    let run: Run

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Theme.ice.opacity(0.12))
                    .frame(width: 44, height: 44)
                Text("\(run.turnCount)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ice)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(run.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(run.turnCount) turns · \(Int(run.maxEdgeAngleDeg))° max edge · \(durationString)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card.opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        )
    }

    private var durationString: String {
        guard let end = run.endedAt else { return "—" }
        let seconds = max(0, Int(end.timeIntervalSince(run.startedAt)))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}
