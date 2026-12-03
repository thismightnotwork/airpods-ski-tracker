import Foundation
import simd

// MARK: - Mesh container & builder (pure math, no SceneKit → unit-testable)

/// A triangle mesh with per-material index groups and smooth vertex normals.
struct MeshData {
    var positions: [SIMD3<Double>] = []
    var normals: [SIMD3<Double>] = []
    /// One index list per material group; all indices reference `positions`.
    var groups: [[Int32]] = []

    var triangleCount: Int { groups.reduce(0) { $0 + $1.count / 3 } }
}

/// Accumulates triangles into a `MeshData`.
/// Vertices are deduplicated by exact position so normals smooth across
/// shared edges, and every face is auto-oriented outward using a
/// caller-supplied hint — winding mistakes can't produce inside-out faces.
final class MeshBuilder {
    private var positions: [SIMD3<Double>] = []
    private var normalAccum: [SIMD3<Double>] = []
    private var groups: [[Int32]]
    private var lookup: [PKey: Int32] = [:]

    private struct PKey: Hashable {
        let x: UInt64, y: UInt64, z: UInt64
        init(_ p: SIMD3<Double>) {
            x = p.x.bitPattern
            y = p.y.bitPattern
            z = p.z.bitPattern
        }
    }

    init(groupCount: Int) {
        groups = Array(repeating: [], count: groupCount)
    }

    var vertexCount: Int { positions.count }

    private func vertex(_ p: SIMD3<Double>) -> Int32 {
        let key = PKey(p)
        if let existing = lookup[key] { return existing }
        let idx = Int32(positions.count)
        positions.append(p)
        normalAccum.append(.zero)
        lookup[key] = idx
        return idx
    }

    func addTriangle(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, group: Int) {
        let n = simd_cross(b - a, c - a)
        guard simd_length(n) > 1e-12 else { return } // degenerate
        let ia = vertex(a)
        let ib = vertex(b)
        let ic = vertex(c)
        groups[group].append(contentsOf: [ia, ib, ic])
        let nrm = n / simd_length(n)
        normalAccum[Int(ia)] += nrm
        normalAccum[Int(ib)] += nrm
        normalAccum[Int(ic)] += nrm
    }

    /// Adds a planar quad (a,b,c,d ordered around the perimeter).
    /// `outward` hints which side the face should face; winding is flipped
    /// automatically when the computed normal disagrees.
    func addQuad(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, _ d: SIMD3<Double>,
                 outward: SIMD3<Double>, group: Int) {
        let n = simd_cross(b - a, d - a)
        if simd_dot(n, outward) >= 0 {
            addTriangle(a, b, c, group: group)
            addTriangle(a, c, d, group: group)
        } else {
            addTriangle(a, d, c, group: group)
            addTriangle(a, c, b, group: group)
        }
    }

    /// Flat cap: triangle fan over `ring` facing `outward`.
    func addCap(_ ring: [SIMD3<Double>], outward: SIMD3<Double>, group: Int) {
        guard ring.count >= 3 else { return }
        var center = SIMD3<Double>.zero
        for p in ring { center += p }
        center /= Double(ring.count)
        for i in 0..<ring.count {
            let a = ring[i]
            let b = ring[(i + 1) % ring.count]
            if simd_dot(simd_cross(b - a, center - a), outward) >= 0 {
                addTriangle(a, b, center, group: group)
            } else {
                addTriangle(a, center, b, group: group)
            }
        }
    }

    func finalize() -> MeshData {
        var normals: [SIMD3<Double>] = []
        normals.reserveCapacity(normalAccum.count)
        for a in normalAccum {
            let l = simd_length(a)
            normals.append(l > 1e-12 ? a / l : SIMD3(0, 1, 0))
        }
        return MeshData(positions: positions, normals: normals, groups: groups)
    }
}

private func sgn(_ v: Double) -> Double { v < 0 ? -1 : 1 }

/// Screen-space stance. Both 3D views film the skier from behind (looking
/// along +Z), so the camera's right is world −X: the right boot must sit at
/// −X to appear on the right-hand side of the screen.
enum BootLayout {
    static func x(sideIsRight: Bool, halfStance: Double = 0.28) -> Double {
        sideIsRight ? -halfStance : halfStance
    }
}

// MARK: - Ski

enum SkiMesh {
    /// Procedural ski: plan-shape sidecut + camber/rocker profile.
    /// Material groups: 0 = top sheet, 1 = metal edges (side walls + caps),
    /// 2 = base. Local space: +z = tip (forward), y = 0 at the two contact
    /// points, ski centered at the origin along z. Closed watertight loft.
    static func ski(
        length: Double = 1.7,
        tipWidth: Double = 0.122,
        waistWidth: Double = 0.066,
        tailWidth: Double = 0.100,
        thickness: Double = 0.013,
        camber: Double = 0.009,
        tipRocker: Double = 0.055,
        tailRocker: Double = 0.020,
        stations: Int = 48
    ) -> MeshData {
        let builder = MeshBuilder(groupCount: 3)
        let n = max(8, stations)
        let halfL = length / 2
        let waistT = 0.46

        func halfWidth(_ t: Double) -> Double {
            let waist = waistWidth / 2
            let tip = tipWidth / 2
            let tail = tailWidth / 2
            if t >= waistT {
                let f = (t - waistT) / (1 - waistT)
                return waist + (tip - waist) * pow(f, 1.6)
            } else {
                let f = (waistT - t) / waistT
                return waist + (tail - waist) * pow(f, 1.6)
            }
        }

        /// Base height relative to the contact points (y = 0 at t = 0.1 / 0.9).
        func baseY(_ t: Double) -> Double {
            var y = 0.0
            let u = (t - 0.10) / 0.80
            if u > 0, u < 1 { y += camber * sin(.pi * u) }
            if t < 0.10 { y += tailRocker * pow((0.10 - t) / 0.10, 2.0) }
            if t > 0.90 { y += tipRocker * pow((t - 0.90) / 0.10, 2.0) }
            return y
        }

        // Station rings: [topLeft, topRight, bottomRight, bottomLeft] — a
        // closed 4-point cross-section, so the loft is watertight.
        var rings: [[SIMD3<Double>]] = []
        rings.reserveCapacity(n + 1)
        for i in 0...n {
            let t = Double(i) / Double(n)
            let hw = halfWidth(t)
            let y0 = baseY(t)
            let z = -halfL + t * length
            rings.append([
                SIMD3(-hw, y0 + thickness, z),
                SIMD3(hw, y0 + thickness, z),
                SIMD3(hw, y0, z),
                SIMD3(-hw, y0, z),
            ])
        }

        // Ring segment k → (material group, outward direction).
        let segments: [(group: Int, outward: SIMD3<Double>)] = [
            (0, SIMD3(0, 1, 0)),    // TL→TR: top sheet
            (1, SIMD3(1, 0, 0)),    // TR→BR: right metal edge
            (2, SIMD3(0, -1, 0)),   // BR→BL: base
            (1, SIMD3(-1, 0, 0)),   // BL→TL: left metal edge
        ]

        for i in 0..<n {
            let r0 = rings[i]
            let r1 = rings[i + 1]
            for k in 0..<4 {
                let k1 = (k + 1) % 4
                builder.addQuad(r0[k], r0[k1], r1[k1], r1[k],
                                outward: segments[k].outward, group: segments[k].group)
            }
        }

        // Tip / tail caps read as edge metal.
        if let tip = rings.last {
            builder.addCap(tip, outward: SIMD3(0, 0, 1), group: 1)
        }
        if let tail = rings.first {
            builder.addCap(tail, outward: SIMD3(0, 0, -1), group: 1)
        }

        return builder.finalize()
    }
}

// MARK: - Boot

enum BootMesh {
    /// Rounded-rectangle ("superellipse") ring in the X–Y plane at a given z.
    static func ringXY(hw: Double, yLow: Double, yHigh: Double, z: Double,
                       count: Int, exponent: Double) -> [SIMD3<Double>] {
        var pts: [SIMD3<Double>] = []
        pts.reserveCapacity(count)
        let h = yHigh - yLow
        let p = 2.0 / exponent
        for i in 0..<count {
            let theta = Double(i) / Double(count) * 2.0 * .pi
            let c = cos(theta), s = sin(theta)
            let x = hw * sgn(c) * pow(abs(c), p)
            let y = yLow + (0.5 + 0.5 * sgn(s) * pow(abs(s), p)) * h
            pts.append(SIMD3(x, y, z))
        }
        return pts
    }

    /// Rounded ring in the X–Z plane at a given y (for the cuff tube).
    static func ringXZ(radius: Double, y: Double, centerZ: Double,
                       count: Int, exponent: Double) -> [SIMD3<Double>] {
        var pts: [SIMD3<Double>] = []
        pts.reserveCapacity(count)
        let p = 2.0 / exponent
        for i in 0..<count {
            let theta = Double(i) / Double(count) * 2.0 * .pi
            let c = cos(theta), s = sin(theta)
            let x = radius * sgn(c) * pow(abs(c), p)
            let z = centerZ + radius * sgn(s) * pow(abs(s), p)
            pts.append(SIMD3(x, y, z))
        }
        return pts
    }

    /// Lofts consecutive rings into a closed surface (optional end caps).
    /// Single material group.
    static func loft(rings: [[SIMD3<Double>]],
                     axisPoints: [SIMD3<Double>],
                     capStartOutward: SIMD3<Double>? = nil,
                     capEndOutward: SIMD3<Double>? = nil) -> MeshData {
        let builder = MeshBuilder(groupCount: 1)
        guard rings.count >= 2 else { return builder.finalize() }

        func outwardHint(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, _ d: SIMD3<Double>,
                         _ axis0: SIMD3<Double>, _ axis1: SIMD3<Double>) -> SIMD3<Double> {
            let centroid = (a + b + c + d) / 4
            let axis = (axis0 + axis1) / 2
            var hint = SIMD3(centroid.x - axis.x, centroid.y - axis.y, centroid.z - axis.z)
            // Drop the along-axis component so side walls point radially out.
            let axisDir = axis1 - axis0
            let along = simd_dot(hint, axisDir) * axisDir
            hint -= along
            if simd_length(hint) < 1e-9 { hint = SIMD3(0, 1, 0) }
            return simd_normalize(hint)
        }

        for i in 0..<(rings.count - 1) {
            let r0 = rings[i], r1 = rings[i + 1]
            guard r0.count == r1.count, !r0.isEmpty else { continue }
            for k in 0..<r0.count {
                let k1 = (k + 1) % r0.count
                let a = r0[k], b = r0[k1], c = r1[k1], d = r1[k]
                let hint = outwardHint(a, b, c, d, axisPoints[i], axisPoints[i + 1])
                builder.addQuad(a, b, c, d, outward: hint, group: 0)
            }
        }
        if let o = capStartOutward, let ring = rings.first {
            builder.addCap(ring, outward: o, group: 0)
        }
        if let o = capEndOutward, let ring = rings.last {
            builder.addCap(ring, outward: o, group: 0)
        }
        return builder.finalize()
    }

    /// Alpine boot shell profile: (z, halfWidth, top height) heel → toe.
    /// Bottom is flat (sole on the binding); the pivot (ankle) is y = 0.
    static let shellProfile: [(z: Double, hw: Double, top: Double)] = [
        (z: -0.335, hw: 0.070, top: -0.050), // heel back
        (z: -0.300, hw: 0.082, top: 0.020),
        (z: -0.220, hw: 0.092, top: 0.055),
        (z: -0.120, hw: 0.100, top: 0.065), // ankle
        (z: -0.010, hw: 0.108, top: 0.020),
        (z: 0.100, hw: 0.118, top: -0.055), // forefoot
        (z: 0.190, hw: 0.112, top: -0.140),
        (z: 0.260, hw: 0.095, top: -0.210),
        (z: 0.305, hw: 0.070, top: -0.260),
        (z: 0.320, hw: 0.045, top: -0.300), // toe cap
    ]

    /// Lofted boot shell. y = 0 is the ankle pivot; sole sits at `bottom`.
    static func shell(bottom: Double = -0.648,
                      ringPoints: Int = 18,
                      exponent: Double = 3.0) -> MeshData {
        var rings: [[SIMD3<Double>]] = []
        var axes: [SIMD3<Double>] = []
        rings.reserveCapacity(shellProfile.count)
        for s in shellProfile {
            rings.append(ringXY(hw: s.hw, yLow: bottom, yHigh: s.top, z: s.z,
                                count: ringPoints, exponent: exponent))
            axes.append(SIMD3(0, (bottom + s.top) / 2, s.z))
        }
        return loft(rings: rings,
                    axisPoints: axes,
                    capStartOutward: SIMD3(0, 0, -1),
                    capEndOutward: SIMD3(0, 0, 1))
    }

    /// Cuff tube around the shin (built vertical; the view node tilts it).
    static func cuff(centerZ: Double = -0.14,
                     yLow: Double = 0.01,
                     yHigh: Double = 0.30,
                     radius: Double = 0.128,
                     rings: Int = 5,
                     ringPoints: Int = 18,
                     exponent: Double = 3.0) -> MeshData {
        var ringsArr: [[SIMD3<Double>]] = []
        var axes: [SIMD3<Double>] = []
        ringsArr.reserveCapacity(rings)
        for i in 0..<rings {
            let f = Double(i) / Double(max(1, rings - 1))
            let y = yLow + (yHigh - yLow) * f
            // Slight flare toward the top so the cuff reads bell-shaped.
            let r = radius * (1.0 + 0.12 * f)
            ringsArr.append(ringXZ(radius: r, y: y, centerZ: centerZ,
                                   count: ringPoints, exponent: exponent))
            axes.append(SIMD3(0, y, centerZ))
        }
        return loft(rings: ringsArr,
                    axisPoints: axes,
                    capStartOutward: SIMD3(0, -1, 0),
                    capEndOutward: SIMD3(0, 1, 0))
    }
}
