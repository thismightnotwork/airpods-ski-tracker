import Foundation

// Re-import the core metrics by compiling Core/Metrics.swift alongside this file.

func assertEqual(_ a: Double, _ b: Double, _ msg: String, eps: Double = 1e-9) {
    if abs(a - b) > eps {
        print("FAIL: \(msg) (got \(a), expected \(b))")
        exit(1)
    } else {
        print("PASS: \(msg)")
    }
}

// earlyEdgingScore
assertEqual(SkiMetrics.earlyEdgingScore([1,2,3,4,5]), 4.0/5.0, "earlyEdging peak at end")
assertEqual(SkiMetrics.earlyEdgingScore([5,4,3,2,1]), 0.0, "earlyEdging peak at start")
assertEqual(SkiMetrics.earlyEdgingScore([1,2]), 0, "earlyEdging too few")

// edgeSimilarity
assertEqual(SkiMetrics.edgeSimilarity(lefts: [30,30], rights: [30,30]), 1.0, "similarity identical")
assertEqual(SkiMetrics.edgeSimilarity(lefts: [30,30], rights: [60,60]), 0.5, "similarity half")
assertEqual(SkiMetrics.edgeSimilarity(lefts: [], rights: [1]), 0, "similarity empty")

// gForce
assertEqual(SkiMetrics.gForce(from: 9.81), 1.0, "gForce 1g")

// edgeAngleDegrees
assertEqual(SkiMetrics.edgeAngleDegrees(roll: .pi/2, baseline: 0), 90.0, "edgeAngle 90deg")

// Quaternion attitude math
import simd
let ident = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
let qz90 = simd_quatd(angle: .pi / 2, axis: simd_double3(0, 0, 1))
let qz90Rel = SkiMetrics.relativeAttitude(current: qz90, baseline: ident)
assertEqual(qz90Rel.vector.x, qz90.vector.x, "relativeAttitude identity baseline")
assertEqual(qz90Rel.vector.y, qz90.vector.y, "relativeAttitude y")
assertEqual(qz90Rel.vector.z, qz90.vector.z, "relativeAttitude z")
assertEqual(qz90Rel.vector.w, qz90.vector.w, "relativeAttitude w")
let relSame = SkiMetrics.relativeAttitude(current: qz90, baseline: qz90)
assertEqual(relSame.vector.w, 1.0, "same pose → identity")
assertEqual(SkiMetrics.relativeAttitude(current: ident, baseline: ident).vector.w, 1.0, "identity→identity")

// averageQuaternion
let avg = SkiMetrics.averageQuaternion([qz90, qz90, qz90])
assertEqual(avg!.vector.w, qz90.vector.w, "averageQuaternion same")
assertEqual(SkiMetrics.averageQuaternion([])?.vector.w ?? -99, -99, "averageQuaternion empty nil")

// slerp endpoints
assertEqual(SkiMetrics.slerp(ident, qz90, t: 0).vector.w, 1.0, "slerp t=0")
assertEqual(SkiMetrics.slerp(ident, qz90, t: 1).vector.w, qz90.vector.w, "slerp t=1")
let mid = SkiMetrics.slerp(ident, qz90, t: 0.5)
assertEqual(mid.vector.w, cos(.pi / 8), "slerp midpoint half-angle")

print("All core tests passed.")