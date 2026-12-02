import Foundation
import simd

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

    // MARK: Quaternion attitude (3D boot preview)

    /// Relative attitude: rotation that takes the baseline pose to the current pose.
    static func relativeAttitude(current: simd_quatd, baseline: simd_quatd) -> simd_quatd {
        simd_mul(simd_conjugate(baseline), current)
    }

    /// Sign-aligned average of a set of quaternions (for calibration windows).
    static func averageQuaternion(_ qs: [simd_quatd]) -> simd_quatd? {
        guard let first = qs.first else { return nil }
        let ref = first.vector
        var acc = simd_double4(repeating: 0)
        for q in qs {
            var v = q.vector
            if simd_dot(v, ref) < 0 { v = -v }
            acc += v
        }
        let n = simd_length(acc)
        guard n > 1e-9 else { return first }
        let norm = acc / n
        return simd_quatd(vector: norm)
    }

    /// Manual slerp (double precision) between two quaternions, t in 0...1.
    static func slerp(_ a: simd_quatd, _ b: simd_quatd, t: Double) -> simd_quatd {
        let va = a.vector
        var vb = b.vector
        var dot = simd_dot(va, vb)
        if dot < 0 {
            vb = -vb
            dot = -dot
        }
        dot = min(1, max(-1, dot))
        let theta = acos(dot)
        var v: simd_double4
        if theta < 1e-6 {
            v = va * (1 - t) + vb * t
        } else {
            let s = sin(theta)
            let wa = sin((1 - t) * theta) / s
            let wb = sin(t * theta) / s
            v = va * wa + vb * wb
        }
        let n = simd_length(v)
        guard n > 1e-9 else { return a }
        let norm = v / n
        return simd_quatd(vector: norm)
    }
}