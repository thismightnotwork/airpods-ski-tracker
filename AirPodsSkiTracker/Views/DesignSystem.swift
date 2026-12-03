import SwiftUI

/// EdgePods visual language: deep alpine night, ice blue for the left boot,
/// ember orange for the right. Every screen shares these tokens.
enum Theme {
    static let night = Color(red: 0.03, green: 0.05, blue: 0.10)
    static let deep = Color(red: 0.05, green: 0.09, blue: 0.16)
    static let card = Color(red: 0.08, green: 0.13, blue: 0.22)
    static let cardStroke = Color.white.opacity(0.08)

    static let ice = Color(red: 0.39, green: 0.75, blue: 1.00)
    static let ember = Color(red: 1.00, green: 0.55, blue: 0.22)
    static let mint = Color(red: 0.34, green: 0.90, blue: 0.64)
    static let danger = Color(red: 1.00, green: 0.33, blue: 0.31)

    static let left = ice
    static let right = ember

    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.40)

    static func sideTint(_ side: BootSide) -> Color {
        side == .left ? left : right
    }
}

/// Full-screen alpine gradient behind every screen. Uses layered radial
/// gradients instead of blurred views so re-rendering the screen at HUD rate
/// never re-runs an expensive Gaussian blur.
struct AppBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.deep, Theme.night, Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Theme.ice.opacity(0.16), .clear],
                center: .topTrailing,
                startRadius: 8,
                endRadius: 420
            )
            RadialGradient(
                colors: [Theme.ember.opacity(0.10), .clear],
                center: .bottomLeading,
                startRadius: 8,
                endRadius: 380
            )
        }
        .ignoresSafeArea()
    }
}

/// Rounded glass-style card used for every content block.
struct Card<Content: View>: View {
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.card.opacity(0.86))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 1)
            )
    }
}

/// Small uppercase label used above values.
struct MicroLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.tertiaryText)
    }
}

/// Compact stat block (used in 2-up and 4-up grids).
struct MetricTile: View {
    let title: String
    let value: String
    var unit: String = ""
    var accent: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MicroLabel(text: title)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
    }
}

/// Live per-boot edge angle card with a centre-zero lean bar.
struct AngleCard: View {
    let side: BootSide
    let degrees: Double
    let estimated: Bool
    let live: Bool
    let calibrated: Bool
    /// Fore/aft lean and rotation, signed and baseline-relative (degrees).
    var pitchDegrees: Double = 0
    var yawDegrees: Double = 0

    private var tint: Color { Theme.sideTint(side) }
    private var label: String { side == .left ? "LEFT BOOT" : "RIGHT BOOT" }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Circle()
                    .fill(live ? tint : Theme.tertiaryText)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
                if estimated {
                    Text("EST")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.ember.opacity(0.18)))
                        .foregroundStyle(Theme.ember)
                }
            }

            if calibrated {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(String(format: "%.0f", abs(degrees)))
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(estimated ? tint.opacity(0.55) : tint)
                    Text("°")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                }
                Text(degrees >= 0 ? "Right edge" : "Left edge")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                Text(String(format: "F/A %+.0f°   Rot %+.0f°", pitchDegrees, yawDegrees))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                LeanBar(degrees: degrees, tint: tint)
            } else {
                Text("—")
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.tertiaryText)
                Text("Not calibrated")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                LeanBar(degrees: 0, tint: tint)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        )
    }
}

/// Centre-zero bar that fills toward the current edge.
struct LeanBar: View {
    let degrees: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let fraction = min(abs(degrees) / 60.0, 1.0)
            let fill = max(4, width * 0.5 * fraction)
            ZStack {
                Capsule().fill(Color.white.opacity(0.07))
                Capsule()
                    .fill(tint)
                    .frame(width: fill)
                    .offset(x: degrees >= 0 ? (width * 0.25 * fraction) : -(width * 0.25 * fraction))
                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 1, height: 10)
            }
        }
        .frame(height: 8)
    }
}

/// Left/right bud connection pill.
struct BudPill: View {
    let side: BootSide
    let live: Bool
    let seen: Bool

    private var dotColor: Color {
        if live { return Theme.mint }
        return seen ? Color.white.opacity(0.35) : Theme.tertiaryText
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(side == .left ? "L" : "R")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(live ? Theme.mint : Theme.secondaryText)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }
}

/// Big filled action button.
struct FilledButtonStyle: ButtonStyle {
    var tint: Color = Theme.ice
    var foreground: Color = Theme.night

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint, tint.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}
