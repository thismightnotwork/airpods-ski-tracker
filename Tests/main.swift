import Foundation
import simd

// Re-import the core metrics by compiling Core/Metrics.swift alongside this file.

func assertEqual(_ a: Double, _ b: Double, _ msg: String, eps: Double = 1e-9) {
    if abs(a - b) > eps {
        print("FAIL: \(msg) (got \(a), expected \(b))")
        exit(1)
    } else {
        print("PASS: \(msg)")
    }
}

// earlyEdgingScore (higher = peak earlier in the turn)
assertEqual(SkiMetrics.earlyEdgingScore([1,2,3,4,5]), 0.0, "earlyEdging peak at end")
assertEqual(SkiMetrics.earlyEdgingScore([5,4,3,2,1]), 1.0, "earlyEdging peak at start")
assertEqual(SkiMetrics.earlyEdgingScore([1,2]), 0, "earlyEdging too few")

// edgeSimilarity
assertEqual(SkiMetrics.edgeSimilarity(lefts: [30,30], rights: [30,30]), 1.0, "similarity identical")
assertEqual(SkiMetrics.edgeSimilarity(lefts: [30,30], rights: [60,60]), 0.5, "similarity half")
assertEqual(SkiMetrics.edgeSimilarity(lefts: [], rights: [1]), 0, "similarity empty")

// gForce (userAcceleration is already in g)
assertEqual(SkiMetrics.gForce(from: 2.5), 2.5, "gForce passthrough")

// edgeAngleDegrees
assertEqual(SkiMetrics.edgeAngleDegrees(roll: .pi/2, baseline: 0), 90.0, "edgeAngle 90deg")

// courseDelta: shortest signed change between two GPS courses
assertEqual(SkiMetrics.courseDelta(from: 350, to: 10), 20, "courseDelta wraps forward")
assertEqual(SkiMetrics.courseDelta(from: 10, to: 350), -20, "courseDelta wraps backward")
assertEqual(SkiMetrics.courseDelta(from: 0, to: 180), 180, "courseDelta 180 keeps sign")
assertEqual(SkiMetrics.courseDelta(from: 0, to: 190), -170, "courseDelta takes the short way")
assertEqual(SkiMetrics.courseDelta(from: 90, to: 90), 0, "courseDelta same heading")

// relativeAngles: every axis is signed and baseline-relative
let neutral = (roll: 0.0, pitch: 0.0, yaw: 0.0)
let rightLean = SkiMetrics.relativeAngles(roll: .pi / 6, pitch: .pi / 9, yaw: .pi / 4,
                                          baselineRoll: neutral.roll,
                                          baselinePitch: neutral.pitch,
                                          baselineYaw: neutral.yaw)
assertEqual(rightLean.edge, 30, "relativeAngles positive edge = right")
assertEqual(rightLean.pitch, 20, "relativeAngles positive pitch = forward", eps: 1e-9)
assertEqual(rightLean.yaw, 45, "relativeAngles positive yaw", eps: 1e-9)
let leftLean = SkiMetrics.relativeAngles(roll: -.pi / 6, pitch: -.pi / 9, yaw: -.pi / 4,
                                         baselineRoll: neutral.roll,
                                         baselinePitch: neutral.pitch,
                                         baselineYaw: neutral.yaw)
assertEqual(leftLean.edge, -30, "relativeAngles negative edge = left")
assertEqual(leftLean.pitch, -20, "relativeAngles negative pitch = back", eps: 1e-9)
assertEqual(leftLean.yaw, -45, "relativeAngles negative yaw", eps: 1e-9)
let wrapped = SkiMetrics.relativeAngles(roll: 0, pitch: -.pi * 170 / 180, yaw: .pi * 175 / 180,
                                        baselineRoll: 0,
                                        baselinePitch: .pi * 170 / 180,
                                        baselineYaw: -.pi * 175 / 180)
assertEqual(wrapped.edge, 0, "relativeAngles edge stays 0")
assertEqual(wrapped.pitch, 20, "relativeAngles pitch wraps short way", eps: 1e-9)
assertEqual(wrapped.yaw, -10, "relativeAngles yaw wraps short way", eps: 1e-9)

// Right boot must render on screen-right (world −X from the behind camera).
assertEqual(BootLayout.x(sideIsRight: true), -0.28, "right boot is at −X")
assertEqual(BootLayout.x(sideIsRight: false), 0.28, "left boot is at +X")
assertEqual(BootLayout.x(sideIsRight: true, halfStance: 0.14), -0.14, "right boot stance override")

// Quaternion attitude math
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

// --- ReplayMath ---

// localPositions: 1 deg east at 47N, 20 m altitude drop
let gp0 = TrackPoint(lat: 47.0, lon: 11.0, alt: 2000, t: 0, speed: 0)
let gp1 = TrackPoint(lat: 47.0, lon: 12.0, alt: 1980, t: 10, speed: 10)
let lp = ReplayMath.localPositions([gp0, gp1])
assertEqual(lp[1].x, (12.0 - 11.0) * ReplayMath.metersPerDegree(lat: 47.0).east, "localPositions east offset", eps: 1e-6)
assertEqual(lp[1].y, -20.0, "localPositions altitude drop", eps: 1e-9)
assertEqual(lp[1].z, 0.0, "localPositions no north offset", eps: 1e-6)

// interpolate: mid-point and endpoints
let ip = ReplayMath.interpolate(points: [gp0, gp1], positions: lp, at: 5.0)!
assertEqual(ip.position.x, lp[1].x * 0.5, "interpolate midpoint x", eps: 1e-6)
assertEqual(ip.position.y, -10.0, "interpolate midpoint y", eps: 1e-6)
assertEqual(ip.heading, ReplayMath.heading(from: lp[0], to: lp[1]), "interpolate segment heading", eps: 1e-9)
assertEqual(ReplayMath.interpolate(points: [gp0, gp1], positions: lp, at: 0)!.position.x, 0, "interpolate at start", eps: 1e-9)
assertEqual(ReplayMath.interpolate(points: [gp0, gp1], positions: lp, at: 99)!.position.x, lp[1].x, "interpolate past end clamps", eps: 1e-6)

// heading: north (+Z) = 0, east (+X) = pi/2
let north = ReplayMath.heading(from: SIMD3(0, 0, 0), to: SIMD3(0, 0, 10))
assertEqual(north, 0.0, "heading north is 0", eps: 1e-9)
let east = ReplayMath.heading(from: SIMD3(0, 0, 0), to: SIMD3(10, 0, 0))
assertEqual(east, .pi/2, "heading east is pi/2", eps: 1e-9)

// ribbon: 3 centerline points -> 6 verts, 12 indices
let rb = ReplayMath.ribbon(vertices: [SIMD3(0,0,0), SIMD3(0,0,10), SIMD3(0,-2,20)], width: 4)
if rb.vertices.count != 6 || rb.indices.count != 12 {
    print("FAIL: ribbon counts (got \(rb.vertices.count) verts, \(rb.indices.count) idx)"); exit(1)
} else { print("PASS: ribbon counts") }

// nearest motion point within tolerance
let mp = [
    MotionPoint(t: 0, side: 1, quat: simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)),
    MotionPoint(t: 1, side: 1, quat: simd_quatd(ix: 0.1, iy: 0, iz: 0, r: 0.995)),
    MotionPoint(t: 2, side: 1, quat: simd_quatd(ix: 0.2, iy: 0, iz: 0, r: 0.98)),
]
if ReplayMath.nearest(points: mp, side: 1, at: 1.4)?.t == 1 { print("PASS: nearest within tolerance") } else { print("FAIL: nearest within tolerance"); exit(1) }
if ReplayMath.nearest(points: mp, side: 1, at: 3.0) == nil { print("PASS: nearest beyond tolerance is nil") } else { print("FAIL: nearest beyond tolerance should be nil"); exit(1) }
if ReplayMath.nearest(points: mp, side: 0, at: 1.0) == nil { print("PASS: nearest wrong side is nil") } else { print("FAIL: nearest wrong side should be nil"); exit(1) }

// MotionPoint quat roundtrip
assertEqual(mp[1].quat.vector.x, 0.1, "MotionPoint quat roundtrip", eps: 1e-9)

// MotionPoint all-axis roundtrip + legacy logs (no angle fields) still decode
let rp = MotionPoint(t: 1, side: 0, quat: ident, rollDeg: 42.5, pitchDeg: -12, yawDeg: 33)
assertEqual(rp.rollDeg ?? -1, 42.5, "MotionPoint rollDeg roundtrip")
assertEqual(rp.pitchDeg ?? -1, -12, "MotionPoint pitchDeg roundtrip")
assertEqual(rp.yawDeg ?? -1, 33, "MotionPoint yawDeg roundtrip")
let legacyJSON = #"{"t":0,"side":0,"x":0,"y":0,"z":0,"w":1}"#.data(using: .utf8)!
if let decoded = try? JSONDecoder().decode(MotionPoint.self, from: legacyJSON),
   decoded.rollDeg == nil, decoded.pitchDeg == nil, decoded.yawDeg == nil {
    print("PASS: legacy MotionPoint decodes without angle fields")
} else {
    print("FAIL: legacy MotionPoint should decode with nil angle fields"); exit(1)
}

// --- SkiMesh / BootMesh ---

// Every undirected edge shared by exactly two triangles → closed, watertight mesh.
func isClosed(_ m: MeshData) -> Bool {
    var counts: [Int64: Int] = [:]
    func key(_ a: Int32, _ b: Int32) -> Int64 {
        let lo = Int64(min(a, b)), hi = Int64(max(a, b))
        return (lo << 32) | hi
    }
    for g in m.groups {
        var i = 0
        while i + 2 < g.count {
            let a = g[i], b = g[i + 1], c = g[i + 2]
            for e in [key(a, b), key(b, c), key(c, a)] { counts[e, default: 0] += 1 }
            i += 3
        }
    }
    return counts.values.allSatisfy { $0 == 2 }
}

func checkMesh(_ m: MeshData, _ name: String) {
    guard !m.groups.isEmpty else { print("FAIL: \(name) no groups"); exit(1) }
    for g in m.groups where g.isEmpty {
        print("FAIL: \(name) has an empty material group"); exit(1)
    }
    let maxIdx = m.groups.reduce(Int32(0)) { max($0, $1.max() ?? 0) }
    if Int(maxIdx) >= m.positions.count {
        print("FAIL: \(name) index out of bounds"); exit(1)
    }
    for p in m.positions where p.x.isNaN || p.y.isNaN || p.z.isNaN {
        print("FAIL: \(name) NaN position"); exit(1)
    }
    for nrm in m.normals {
        if abs(simd_length(nrm) - 1.0) > 1e-6 {
            print("FAIL: \(name) non-unit normal"); exit(1)
        }
    }
    if !isClosed(m) {
        print("FAIL: \(name) not watertight (edges not shared by exactly 2 triangles)"); exit(1)
    }
    print("PASS: \(name) mesh valid (\(m.positions.count) verts, \(m.triangleCount) tris)")
}

let ski = SkiMesh.ski()
checkMesh(ski, "ski")
if ski.groups.count != 3 { print("FAIL: ski should have 3 material groups"); exit(1) }
print("PASS: ski material groups (top/edges/base)")

// Ski bounds: length along z, width within tip width, camber underfoot
var minZ = Double.infinity, maxZ = -Double.infinity
var maxY = -Double.infinity
for p in ski.positions {
    minZ = min(minZ, p.z); maxZ = max(maxZ, p.z); maxY = max(maxY, p.y)
}
assertEqual(maxZ - minZ, 1.7, "ski length spans 1.7 m", eps: 1e-6)
// Highest point is the tip, where baseY = tipRocker; the top sheet adds thickness.
assertEqual(maxY, 0.055 + 0.013, "ski top = tip rocker + thickness", eps: 1e-3)

let shell = BootMesh.shell()
checkMesh(shell, "boot shell")
let cuff = BootMesh.cuff()
checkMesh(cuff, "boot cuff")

// Shell profile sanity: widest at forefoot, toe cap narrower
let forefoot = shell.positions.filter { $0.z > 0.08 && $0.z < 0.12 }.map { abs($0.x) }
let toe = shell.positions.filter { $0.z > 0.30 }.map { abs($0.x) }
if let ffMax = forefoot.max(), let toeMax = toe.max(), ffMax <= toeMax + 1e-9 {
    print("FAIL: forefoot should be wider than toe cap"); exit(1)
} else {
    print("PASS: forefoot wider than toe cap")
}

print("All core tests passed.")