import Foundation
import SwiftData

@Model
final class Run {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
    var distanceMeters: Double
    var verticalDropMeters: Double
    var maxSpeedMps: Double
    var turnCount: Int
    var avgEdgeAngleDeg: Double
    var maxEdgeAngleDeg: Double
    var edgeSimilarity: Double // 0..1, L vs R
    var maxGForce: Double
    /// GPS trail recorded during the run (JSON-encoded [TrackPoint]).
    var trackData: Data?
    /// Decimated baseline-relative motion log (JSON-encoded [MotionPoint]).
    var motionLogData: Data?
    @Relationship(deleteRule: .cascade) var turns: [Turn]

    init(startedAt: Date = .now) {
        self.id = UUID()
        self.startedAt = startedAt
        self.distanceMeters = 0
        self.verticalDropMeters = 0
        self.maxSpeedMps = 0
        self.turnCount = 0
        self.avgEdgeAngleDeg = 0
        self.maxEdgeAngleDeg = 0
        self.edgeSimilarity = 0
        self.maxGForce = 0
        self.trackData = nil
        self.motionLogData = nil
        self.turns = []
    }
}

@Model
final class Turn {
    var id: UUID
    var index: Int
    var startedAt: Date
    var durationSec: Double
    var side: String // "L" or "R" (direction of turn)
    var maxEdgeAngleLeftDeg: Double
    var maxEdgeAngleRightDeg: Double
    var peakGForce: Double
    var earlyEdgingScore: Double // 0..1

    init(index: Int, startedAt: Date, side: String) {
        self.id = UUID()
        self.index = index
        self.startedAt = startedAt
        self.durationSec = 0
        self.side = side
        self.maxEdgeAngleLeftDeg = 0
        self.maxEdgeAngleRightDeg = 0
        self.peakGForce = 0
        self.earlyEdgingScore = 0
    }
}
