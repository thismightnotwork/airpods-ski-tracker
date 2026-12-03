import SwiftUI
import Charts

struct RunDetailView: View {
    let run: Run

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(spacing: 14) {
                    hero
                    statGrid
                    if !run.turns.isEmpty {
                        turnChart
                    }
                    turnList
                }
                .padding(16)
            }
        }
        .navigationTitle("Run")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(run.startedAt.formatted(date: .complete, time: .omitted))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                    Text(run.startedAt.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                Spacer()
                if run.trackData != nil {
                    NavigationLink {
                        RunReplayView(run: run)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                            Text("3D Replay")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.night)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Theme.ice))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 0) {
                heroStat("\(run.turnCount)", "Turns")
                heroDivider
                heroStat(String(format: "%.0f°", run.maxEdgeAngleDeg), "Max edge")
                heroDivider
                heroStat(String(format: "%.2f g", run.maxGForce), "Peak g")
                heroDivider
                heroStat(durationString, "Time")
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.ice.opacity(0.20), Theme.card.opacity(0.94)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Theme.ice.opacity(0.18), lineWidth: 1)
        )
    }

    private var heroDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(width: 1, height: 28)
    }

    private func heroStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            MicroLabel(text: label)
        }
        .frame(maxWidth: .infinity)
    }

    private var statGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
            spacing: 10
        ) {
            MetricTile(title: "Distance", value: String(format: "%.0f", run.distanceMeters), unit: "m")
            MetricTile(title: "Vertical", value: String(format: "%.0f", run.verticalDropMeters), unit: "m")
            MetricTile(title: "Avg edge", value: String(format: "%.0f", run.avgEdgeAngleDeg), unit: "°", accent: Theme.ice)
            MetricTile(title: "Max speed", value: String(format: "%.0f", run.maxSpeedMps * 3.6), unit: "km/h")
            MetricTile(
                title: "Turn symmetry",
                value: String(format: "%.0f", run.edgeSimilarity * 100),
                unit: "%",
                accent: run.edgeSimilarity > 0.8 ? Theme.mint : Theme.ember
            )
            MetricTile(title: "Peak g", value: String(format: "%.2f", run.maxGForce), unit: "g", accent: Theme.ember)
        }
    }

    private var turnChart: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Edge angle by turn")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                HStack(spacing: 10) {
                    legendDot(Theme.left, "Left")
                    legendDot(Theme.right, "Right")
                }
            }
            Chart(sortedTurns) { turn in
                BarMark(
                    x: .value("Turn", turn.index),
                    y: .value("Edge °", max(turn.maxEdgeAngleLeftDeg, turn.maxEdgeAngleRightDeg))
                )
                .cornerRadius(4)
                .foregroundStyle(turn.side == "L" ? Theme.left : Theme.right)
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
            .frame(height: 190)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.card.opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        )
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var turnList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Turns")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)

            if run.turns.isEmpty {
                Text("No turns detected on this run.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(sortedTurns) { turn in
                    HStack(spacing: 10) {
                        Text("\(turn.index + 1)")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(turn.side == "L" ? Theme.left : Theme.right)
                            .frame(width: 26, alignment: .leading)
                        Text(turn.side == "L" ? "Left" : "Right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 42, alignment: .leading)
                        Spacer()
                        Text(String(format: "%.0f° peak", max(turn.maxEdgeAngleLeftDeg, turn.maxEdgeAngleRightDeg)))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondaryText)
                        Text(String(format: "%.2fg", turn.peakGForce))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.ember)
                            .frame(width: 44, alignment: .trailing)
                    }
                    .padding(.vertical, 7)
                    if turn.id != sortedTurns.last?.id {
                        Rectangle()
                            .fill(Color.white.opacity(0.06))
                            .frame(height: 1)
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.card.opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        )
    }

    private var sortedTurns: [Turn] {
        run.turns.sorted { $0.index < $1.index }
    }

    private var durationString: String {
        guard let end = run.endedAt else { return "—" }
        let seconds = max(0, Int(end.timeIntervalSince(run.startedAt)))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}
