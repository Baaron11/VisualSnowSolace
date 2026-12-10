// EyeLabMath.swift
// Visual Snow Solace
//
// Small, pure geometry helpers used by the Eye Lab. Double precision
// throughout; ARKit's Float matrices are converted on the way in.

import Foundation
import simd

nonisolated enum EyeLabMath {

    static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    static func toDouble(_ m: simd_float4x4) -> simd_double4x4 {
        simd_double4x4(columns: (SIMD4<Double>(m.columns.0),
                                 SIMD4<Double>(m.columns.1),
                                 SIMD4<Double>(m.columns.2),
                                 SIMD4<Double>(m.columns.3)))
    }

    /// Translation component of a rigid transform.
    static func translation(_ m: simd_double4x4) -> SIMD3<Double> {
        SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    /// Unit +z axis of a transform (ARKit eyes look along their +z).
    static func zAxis(_ m: simd_double4x4) -> SIMD3<Double> {
        simd_normalize(SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    }

    static func rotation(_ m: simd_double4x4) -> simd_double3x3 {
        simd_double3x3(columns: (SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                 SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                 SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)))
    }

    // MARK: Euler angles

    /// Builds R = Ry(yaw) · Rx(pitch) · Rz(roll). Angles in degrees.
    static func rotationYXZ(yawDeg: Double, pitchDeg: Double, rollDeg: Double) -> simd_double3x3 {
        let y = radians(yawDeg), x = radians(pitchDeg), z = radians(rollDeg)
        let ry = simd_double3x3(rows: [SIMD3(cos(y), 0, sin(y)),
                                       SIMD3(0, 1, 0),
                                       SIMD3(-sin(y), 0, cos(y))])
        let rx = simd_double3x3(rows: [SIMD3(1, 0, 0),
                                       SIMD3(0, cos(x), -sin(x)),
                                       SIMD3(0, sin(x), cos(x))])
        let rz = simd_double3x3(rows: [SIMD3(cos(z), -sin(z), 0),
                                       SIMD3(sin(z), cos(z), 0),
                                       SIMD3(0, 0, 1)])
        return ry * rx * rz
    }

    /// Inverse of `rotationYXZ`: returns (yaw, pitch, roll) in degrees.
    /// simd matrices are column-major, so element (row r, col c) is
    /// `m.columns.c[r]`.
    static func eulerYXZ(_ m: simd_double3x3) -> (yaw: Double, pitch: Double, roll: Double) {
        let r12 = m.columns.2.y
        let r02 = m.columns.2.x
        let r22 = m.columns.2.z
        let r10 = m.columns.0.y
        let r11 = m.columns.1.y
        let pitch = asin(min(max(-r12, -1), 1))
        let yaw = atan2(r02, r22)
        let roll = atan2(r10, r11)
        return (degrees(yaw), degrees(pitch), degrees(roll))
    }

    // MARK: Angles between directions

    /// Unsigned angle between two vectors in degrees (atan2 form, stable
    /// for very small angles where acos loses precision).
    static func angleBetweenDeg(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let crossLen = simd_length(simd_cross(a, b))
        let dot = simd_dot(a, b)
        return degrees(atan2(crossLen, dot))
    }

    /// Yaw / pitch (degrees) of a direction expressed in ARKit face space
    /// (+x = subject's left, +y = up, +z = out of the face).
    /// Positive yaw = toward the subject's right, positive pitch = up.
    static func eyeAngles(forwardInFace d: SIMD3<Double>) -> (yaw: Double, pitch: Double) {
        let yaw = atan2(-d.x, d.z)
        let pitch = atan2(d.y, sqrt(d.x * d.x + d.z * d.z))
        return (degrees(yaw), degrees(pitch))
    }

    /// Vergence between two gaze rays, degrees. Positive when the rays
    /// converge (each eye turned toward the other), negative when diverging.
    static func signedVergenceDeg(leftOrigin: SIMD3<Double>, leftDirection: SIMD3<Double>,
                                  rightOrigin: SIMD3<Double>, rightDirection: SIMD3<Double>) -> Double {
        let angle = angleBetweenDeg(leftDirection, rightDirection)
        let baseline = rightOrigin - leftOrigin
        let sign: Double = simd_dot(leftDirection - rightDirection, baseline) >= 0 ? 1 : -1
        return sign * angle
    }

    // MARK: Basic statistics

    static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Sample standard deviation (n − 1).
    static func standardDeviation(_ values: [Double]) -> Double? {
        guard values.count > 1, let m = mean(values) else { return nil }
        let ss = values.reduce(0) { $0 + ($1 - m) * ($1 - m) }
        return sqrt(ss / Double(values.count - 1))
    }

    /// Least-squares slope of y on x, nil with fewer than two distinct x.
    static func linearSlope(xs: [Double], ys: [Double]) -> Double? {
        guard xs.count == ys.count, xs.count > 1,
              let mx = mean(xs), let my = mean(ys) else { return nil }
        var sxy = 0.0, sxx = 0.0
        for i in xs.indices {
            sxy += (xs[i] - mx) * (ys[i] - my)
            sxx += (xs[i] - mx) * (xs[i] - mx)
        }
        guard sxx > 1e-12 else { return nil }
        return sxy / sxx
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}
