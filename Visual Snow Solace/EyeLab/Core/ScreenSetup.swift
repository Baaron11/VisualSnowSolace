// ScreenSetup.swift
// Visual Snow Solace
//
// Per-screen setup that the geometry model cannot read from the system,
// all keyed by ScreenGeometry.screenKey so a foldable keeps one set of
// values per display:
//
// - Camera mounting rotation: on some displays (e.g. a foldable's inner
//   screen) the face-tracking camera is physically rotated relative to the
//   display's "up". ARKit's viewMatrix(for:) assumes it is not, so every
//   camera-space vector comes out rotated about the camera's z axis and a
//   level head reads ≈ ±90° roll. See CameraMounting.
// - Camera location chosen by the user (portrait window points).
// - Physical-scale calibration (points per mm) and how it was measured.
//
// Pure value types and math only: no UIKit / SwiftUI.

import Foundation
import simd

// MARK: - Stored values

/// Where ScreenGeometry.cameraPositionPt came from.
nonisolated enum CameraPositionSource: String, Codable, Sendable {
    /// Built-in DeviceDisplayTable entry for this screen size.
    case table
    /// Placed by the user in Screen setup.
    case user
    /// Nothing known: top centre of the screen.
    case fallback
}

/// Snapshot of everything the user has stored per screen, mirrored from
/// AppSettings into the tracking session.
nonisolated struct ScreenSetupValues: Equatable, Sendable {
    /// Credit-card / ruler calibrations, points per millimetre.
    var pointsPerMMByScreen: [String: Double] = [:]
    /// Camera mounting rotation in degrees (0, 90, 180 or 270).
    var mountingRotationByScreen: [String: Int] = [:]
    /// User-placed camera location, portrait window points.
    var cameraPositionByScreen: [String: Point2] = [:]
    /// How each scale calibration was measured.
    var scaleCalibrationByScreen: [String: ScaleCalibrationInfo] = [:]
}

// MARK: - Camera mounting rotation

/// Math for the camera mounting rotation.
///
/// Convention: `mountingDeg` (m) is the roll a level head reads when no
/// correction is applied, snapped to a multiple of 90° and normalised to
/// 0..<360. ARKit's UI-aligned camera axes are then the display-aligned
/// axes rotated by m about the camera z axis:
///
///     cameraFromWorld_ARKit = Rz(m) · cameraFromWorld_display
///
/// so the correction pre-multiplies the view matrix with Rz(−m):
///
///     cameraFromWorld_display = Rz(−m) · cameraFromWorld_ARKit
///
/// Because it is applied to the view matrix (a change of basis of camera
/// space), every quantity derived from camera space — head pose, eye
/// positions and gaze rays, the eye midpoint, the projected gaze point and
/// vergence — is corrected consistently. Distances and vergence are
/// rotation-invariant and do not change at all.
nonisolated enum CameraMounting {

    /// The only values ever stored. Fine (non-90°) offsets are never stored:
    /// a user's real habitual head tilt is measured, not zeroed out.
    static let allowedDegrees = [0, 90, 180, 270]

    /// Snaps any angle to the nearest multiple of 90°, normalised to 0..<360.
    static func snap(_ degrees: Double) -> Int {
        guard degrees.isFinite else { return 0 }
        let quarterTurns = Int((degrees / 90).rounded())
        return ((quarterTurns % 4) + 4) % 4 * 90
    }

    /// Normalises a stored value (anything, defensively) to one of `allowedDegrees`.
    static func normalized(_ degrees: Int) -> Int {
        snap(Double(degrees))
    }

    /// Wraps an angle into (−180, 180].
    static func wrap180(_ degrees: Double) -> Double {
        var a = degrees.truncatingRemainder(dividingBy: 360)
        if a > 180 { a -= 360 }
        if a <= -180 { a += 360 }
        return a
    }

    /// Rotation by `degrees` about the z axis, as a rigid 4×4 transform.
    static func rotationZ(degrees: Double) -> simd_double4x4 {
        let r = EyeLabMath.radians(degrees)
        let c = cos(r), s = sin(r)
        return simd_double4x4(columns: (SIMD4(c, s, 0, 0),
                                        SIMD4(-s, c, 0, 0),
                                        SIMD4(0, 0, 1, 0),
                                        SIMD4(0, 0, 0, 1)))
    }

    /// Display-aligned view matrix from ARKit's view matrix:
    /// Rz(−m) · cameraFromWorld. Identity for m = 0.
    static func correctedCameraFromWorld(_ cameraFromWorld: simd_double4x4, mountingDeg: Int) -> simd_double4x4 {
        let m = normalized(mountingDeg)
        guard m != 0 else { return cameraFromWorld }
        return rotationZ(degrees: -Double(m)) * cameraFromWorld
    }
}

// MARK: - Mounting detection

/// Watches the uncorrected head roll for about a second and decides
/// whether the camera looks rotated by a quarter / half turn.
///
/// Decision rule: the (circular) median roll must lie within ±`toleranceDeg`
/// of 90°, 180° or −90°, and at least `agreementFraction` of the samples
/// must lie within that tolerance too. A median near 0° means "upright".
/// Anything else is unclear (e.g. the head moved a lot) and the detector
/// starts over.
nonisolated struct CameraMountingDetector: Sendable {

    enum Result: Equatable, Sendable {
        /// Not enough tracked samples yet.
        case pending
        /// Median within tolerance of 0°: no rotation.
        case upright
        /// Median within tolerance of a non-zero multiple of 90°: the value to store.
        case rotated(Int)
        /// Samples too spread out or between candidates.
        case unclear
    }

    var windowS: Double = 1.0
    var minSamples: Int = 20
    var toleranceDeg: Double = 20
    var agreementFraction: Double = 0.7

    private(set) var samples: [(t: Double, roll: Double)] = []

    init(windowS: Double = 1.0, minSamples: Int = 20, toleranceDeg: Double = 20, agreementFraction: Double = 0.7) {
        self.windowS = windowS
        self.minSamples = minSamples
        self.toleranceDeg = toleranceDeg
        self.agreementFraction = agreementFraction
    }

    mutating func reset() { samples = [] }

    /// Feeds one sample. Untracked samples are ignored. Returns a decision
    /// once `windowS` seconds of tracked samples have been seen.
    mutating func add(rollDeg: Double, at t: Double, tracked: Bool) -> Result {
        guard tracked, rollDeg.isFinite else { return .pending }
        // A long gap means the face was lost: start over.
        if let last = samples.last, t - last.t > 0.5 || t < last.t { samples = [] }
        samples.append((t, rollDeg))
        guard let first = samples.first, t - first.t >= windowS, samples.count >= minSamples else {
            return .pending
        }
        let result = Self.decide(samples.map { $0.roll }, toleranceDeg: toleranceDeg, agreementFraction: agreementFraction)
        samples = []
        return result
    }

    /// Circular median: median of the deviations from the circular mean,
    /// so values around ±180° do not average to 0.
    static func circularMedian(_ rolls: [Double]) -> Double? {
        guard !rolls.isEmpty else { return nil }
        let s = rolls.reduce(0) { $0 + sin(EyeLabMath.radians($1)) }
        let c = rolls.reduce(0) { $0 + cos(EyeLabMath.radians($1)) }
        let center = EyeLabMath.degrees(atan2(s, c))
        let deviations = rolls.map { CameraMounting.wrap180($0 - center) }
        guard let m = EyeLabMath.median(deviations) else { return nil }
        return CameraMounting.wrap180(center + m)
    }

    static func decide(_ rolls: [Double], toleranceDeg: Double = 20, agreementFraction: Double = 0.7) -> Result {
        guard let median = circularMedian(rolls) else { return .pending }
        let snapped = CameraMounting.snap(median)
        guard abs(CameraMounting.wrap180(median - Double(snapped))) <= toleranceDeg else { return .unclear }
        let agreeing = rolls.filter { abs(CameraMounting.wrap180($0 - Double(snapped))) <= toleranceDeg }.count
        guard Double(agreeing) >= agreementFraction * Double(rolls.count) else { return .unclear }
        return snapped == 0 ? .upright : .rotated(snapped)
    }
}

/// A detected rotation waiting for the user (auto) or for Screen setup (manual).
nonisolated struct CameraMountingSuggestion: Equatable, Sendable {
    var screenKey: String
    var degrees: Int
    /// True when the user pressed "Re-detect": stored without a prompt,
    /// including 0°.
    var isManual: Bool
}

// MARK: - Scale calibration

nonisolated enum ScaleCalibrationAxis: String, Codable, Sendable, CaseIterable {
    /// Across the screen's portrait width (short axis).
    case width
    /// Along the screen's portrait height (long axis).
    case height
}

nonisolated enum ScaleCalibrationReference: String, Codable, Sendable, CaseIterable {
    /// ID-1 card short side, 53.98 mm.
    case cardShortSide
    /// ID-1 card long side, 85.60 mm.
    case cardLongSide
    /// A ruler held against the screen, user-chosen length.
    case ruler
}

/// How the stored points-per-mm value for a screen was measured.
nonisolated struct ScaleCalibrationInfo: Codable, Equatable, Sendable {
    var axis: ScaleCalibrationAxis
    var reference: ScaleCalibrationReference
    /// Physical length matched on screen, millimetres.
    var referenceMM: Double
}

nonisolated enum ScaleCalibrationMath {

    /// Ruler lengths offered, millimetres.
    static let rulerLengthsMM: [Double] = [20, 30, 40, 50]
    /// Slider range around the estimated length: ±40 %.
    static let sliderFraction = 0.4
    /// Fine adjustment step, points.
    static let fineStepPt = 0.1

    static func referenceMM(_ reference: ScaleCalibrationReference, rulerMM: Double) -> Double {
        switch reference {
        case .cardShortSide: return PhysicalScale.cardHeightMM
        case .cardLongSide: return PhysicalScale.cardWidthMM
        case .ruler: return rulerMM
        }
    }

    /// Whether `mm` fits along an axis of `axisLengthPt` points at `pointsPerMM`.
    static func fits(mm: Double, axisLengthPt: Double, pointsPerMM: Double) -> Bool {
        mm * pointsPerMM <= axisLengthPt
    }

    /// Height when the card's short side cannot fit across the width at the
    /// estimated scale (e.g. a foldable's narrow outer screen), else width.
    static func defaultAxis(portraitWidthPt: Double, estimatedPointsPerMM: Double) -> ScaleCalibrationAxis {
        fits(mm: PhysicalScale.cardHeightMM, axisLengthPt: portraitWidthPt, pointsPerMM: estimatedPointsPerMM)
            ? .width : .height
    }

    /// References that can be used on an axis. The card's long side is only
    /// offered if it fits at the estimated scale; the short side and the
    /// ruler are always offered (the slider is limited to the axis length).
    static func availableReferences(axisLengthPt: Double, estimatedPointsPerMM: Double) -> [ScaleCalibrationReference] {
        var result: [ScaleCalibrationReference] = [.cardShortSide]
        if fits(mm: PhysicalScale.cardWidthMM, axisLengthPt: axisLengthPt, pointsPerMM: estimatedPointsPerMM) {
            result.append(.cardLongSide)
        }
        result.append(.ruler)
        return result
    }

    /// Slider range for the on-screen length of the reference, points:
    /// ±40 % around the estimate, never longer than the axis (edge to edge).
    static func lengthRange(referenceMM: Double, estimatedPointsPerMM: Double,
                            axisLengthPt: Double) -> ClosedRange<Double> {
        let estimate = referenceMM * estimatedPointsPerMM
        let upper = max(1, min(estimate * (1 + sliderFraction), axisLengthPt))
        let lower = min(max(1, estimate * (1 - sliderFraction)), upper - 1)
        return max(0.5, lower)...upper
    }

    static func pointsPerMM(lengthPt: Double, referenceMM: Double) -> Double? {
        guard referenceMM > 0, lengthPt > 0, lengthPt.isFinite else { return nil }
        return lengthPt / referenceMM
    }
}

// MARK: - Status

/// What Screen setup still needs for a screen, for the menu row and the
/// banner on test intros (which points to Screen setup but never blocks).
nonisolated struct ScreenSetupStatus: Equatable, Sendable {
    /// No camera mounting rotation stored for this screen (0° is applied).
    var mountingMissing: Bool
    /// Camera position is the top-centre fallback.
    var cameraFallback: Bool

    init(_ geometry: ScreenGeometry) {
        mountingMissing = geometry.cameraMountingRotationDeg == nil
        cameraFallback = geometry.cameraPositionSource == .fallback
    }

    var needsAttention: Bool { mountingMissing || cameraFallback }
}
