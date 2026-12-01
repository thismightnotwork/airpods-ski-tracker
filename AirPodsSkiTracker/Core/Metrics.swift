import Foundation

/// Pure, framework-free metric helpers shared by the app and the validation harness.
enum SkiMetrics {
    /// Fraction of a turn spent building edge before peak; higher = earlier edging.
    static func earlyEdgingScore(_ series: [Double]) -> Double {
        guard series.count > 4 else { return 0 }
        let peakIdx = series.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
        return Double(peakIdx) / Double(series.count)
    }

    /// 0..1 similarity between left and right edge angles (1 = identical).
    static func edgeSimilarity(lefts: [Double], rights: [Double]) -> Double {
        guard !lefts.isEmpty, !rights.isEmpty else { return 0 }
        let lMean = lefts.reduce(0, +) / Double(lefts.count)
        let rMean = rights.reduce(0, +) / Double(rights.count)
        let denom = max(lMean, rMean)
        return denom > 0 ? 1 - abs(lMean - rMean) / denom : 0
    }

    /// Convert an acceleration magnitude (m/s^2) to g.
    static func gForce(from accelMagnitude: Double) -> Double {
        accelMagnitude / 9.81
    }

    /// Baseline-corrected edge angle in degrees.
    static func edgeAngleDegrees(roll: Double, baseline: Double) -> Double {
        (roll - baseline) * 180.0 / .pi
    }
}