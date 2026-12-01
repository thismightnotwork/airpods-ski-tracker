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

print("All core tests passed.")