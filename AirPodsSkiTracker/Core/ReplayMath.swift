import Foundation
import simd

/// One GPS sample saved during a run (serialized to Run.trackData as JSON).
struct TrackPoint: Codable {
    var lat: Double
    var lon: Double
    var alt: Double
    var t: Double      // seconds since run start
    var speed: Double  // m/s
}

/// One decimated motion sample saved during a run (Run.motionLogData as JSON).
/// The quaternion is the baseline-relative attitude captured at record time,
/// so replay needs no recalibration.
struct MotionPoint: Codable {
    var t: Double      // seconds since run start
    var side: Int      // 0 = left boot, 1 = right boot
    var x: Double; var y: Double; var z: Double; var w: Double // quaternion
    /// Signed baseline-relative roll (degrees) captured at record time.
    /// Optional so motion logs written by earlier builds still decode.
    var rollDeg: Double?
    /// Baseline-relative fore/aft lean and rotation (degrees). Optional for
    /// backward compatibility with logs from earlier builds.
    var pitchDeg: Double?
    var yawDeg: Double?

    var quat: simd_quatd { simd_quatd(vector: simd_double4(x, y, z, w)) }

    init(t: Double, side: Int, quat: simd_quatd, rollDeg: Double? = nil,
         pitchDeg: Double? = nil, yawDeg: Double? = nil) {
        let v = quat.vector
        self.t = t
        self.side = side
        self.x = v.x; self.y = v.y; self.z = v.z; self.w = v.w
        self.rollDeg = rollDeg
        self.pitchDeg = pitchDeg
        self.yawDeg = yawDeg
    }
}

/// Pure math for the 3D run replay: GPS→local meters, interpolation along the
/// track, terrain ribbon meshing, and nearest-motion-point lookup.
enum ReplayMath {
    /// Meters per degree of latitude / longitude at a given latitude.
    static func metersPerDegree(lat: Double) -> (north: Double, east: Double) {
        let north = 110_540.0
        let east = 111_320.0 * cos(lat * .pi / 180.0)
        return (north, east)
    }

    /// Converts GPS track points to local meters: origin at the first point,
    /// +x east, +y altitude above start, +z north.
    static func localPositions(_ points: [TrackPoint]) -> [SIMD3<Double>] {
        guard let p0 = points.first else { return [] }
        let m = metersPerDegree(lat: p0.lat)
        return points.map { p in
            SIMD3<Double>(
                (p.lon - p0.lon) * m.east,
                p.alt - p0.alt,
                (p.lat - p0.lat) * m.north
            )
        }
    }

    /// Interpolated position + heading (yaw, radians about +Y, 0 = north/+Z)
    /// at time `t` seconds since run start. Binary search over sorted points.
    static func interpolate(points: [TrackPoint], positions: [SIMD3<Double>], at t: Double)
        -> (position: SIMD3<Double>, heading: Double)? {
        guard points.count >= 2, points.count == positions.count else { return nil }
        if t <= points[0].t {
            return (positions[0], heading(from: positions[0], to: positions[1]))
        }
        let last = points.count - 1
        if t >= points[last].t {
            return (positions[last], heading(from: positions[last - 1], to: positions[last]))
        }
        var lo = 0
        var hi = last
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = points[lo]
        let b = points[hi]
        let f = (t - a.t) / max(b.t - a.t, 1e-6)
        let pos = positions[lo] + (positions[hi] - positions[lo]) * f
        return (pos, heading(from: positions[lo], to: positions[hi]))
    }

    /// Yaw that aligns an object's +Z axis with the direction a→b (horizontal).
    static func heading(from a: SIMD3<Double>, to b: SIMD3<Double>) -> Double {
        let dx = b.x - a.x
        let dz = b.z - a.z
        if abs(dx) < 1e-6 && abs(dz) < 1e-6 { return 0 }
        return atan2(dx, dz)
    }

    /// Builds a flat ribbon mesh hugging the track (the slope surface).
    /// Returns vertex pairs (left/right of centerline) and triangle indices.
    static func ribbon(vertices positions: [SIMD3<Double>], width: Double, lift: Double = 0)
        -> (vertices: [SIMD3<Double>], indices: [Int32]) {
        guard positions.count >= 2 else { return ([], []) }
        var verts: [SIMD3<Double>] = []
        verts.reserveCapacity(positions.count * 2)
        for i in 0..<positions.count {
            let p = positions[i]
            let prev = positions[max(i - 1, 0)]
            let next = positions[min(i + 1, positions.count - 1)]
            var dir = next - prev
            dir.y = 0
            let len = simd_length(dir)
            let perp: SIMD3<Double> = len > 1e-6 ? SIMD3(-dir.z, 0, dir.x) / len : SIMD3(1, 0, 0)
            let half = perp * (width / 2)
            verts.append(SIMD3(p.x + half.x, p.y + lift, p.z + half.z))
            verts.append(SIMD3(p.x - half.x, p.y + lift, p.z - half.z))
        }
        var indices: [Int32] = []
        indices.reserveCapacity((positions.count - 1) * 6)
        for i in 0..<(positions.count - 1) {
            let a = Int32(i * 2)
            let b = a + 1
            let c = Int32((i + 1) * 2)
            let d = c + 1
            indices.append(contentsOf: [a, c, b, b, c, d])
        }
        return (verts, indices)
    }

    /// Nearest logged motion point for a side at time `t`, within tolerance.
    /// `points` must be sorted by t. Returns nil when the side has no recent data.
    static func nearest(points: [MotionPoint], side: Int, at t: Double, tolerance: Double = 0.6) -> MotionPoint? {
        let sidePoints = points.filter { $0.side == side }
        return nearestIn(sidePoints, at: t, tolerance: tolerance)
    }

    /// Nearest point in an already side-filtered, time-sorted array — O(log n),
    /// safe to call every animation frame.
    static func nearestIn(_ points: [MotionPoint], at t: Double, tolerance: Double = 0.6) -> MotionPoint? {
        guard let first = points.first, let last = points.last else { return nil }
        if t <= first.t { return abs(first.t - t) <= tolerance ? first : nil }
        if t >= last.t { return abs(last.t - t) <= tolerance ? last : nil }
        var lo = 0
        var hi = points.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = points[lo]
        let b = points[hi]
        let best = abs(a.t - t) <= abs(b.t - t) ? a : b
        return abs(best.t - t) <= tolerance ? best : nil
    }
}