// DissociatedAlignmentAnalysis.swift
// Visual Snow Solace
//
// Pure math for the dissociated alignment test: converting the on-screen
// offset between the line (seen by one eye) and the dot (seen by the
// other) into prism dioptres, classifying the direction, and summarising
// trials. SwiftUI-free so it can be unit tested.
//
// Geometry: with the two eyes dissociated by the anaglyph filters, the
// user moves the dot until it *appears* on the line. The dot then sits
// where the dot-eye's line of sight meets the screen, while the line-eye
// fixates the line. So the physical offset between them is the
// misalignment of the two lines of sight at the screen plane.
//
//   offset_cm = offset_pt / (points per mm) / 10
//   Δ         = offset_cm / distance_m        (1 Δ = 1 cm at 1 m)
//
// Direction (screen axes: +x = viewer's right, +y = up):
// - The dot-eye's line of sight landing on the NASAL side of the line-eye's
//   means the lines of sight cross in front of the screen: eso.
//   For the right eye nasal is the viewer's left (−x); for the left eye it
//   is the viewer's right (+x).
// - The dot-eye's line of sight landing ABOVE the line-eye's means the
//   dot-eye is higher: hyper of the dot-eye (= hypo of the other eye).
//
// Roll correction: eso/exo and hyper are defined relative to the head
// (along / across the line between the eyes), but the offset is measured
// in screen axes. With the head rolled by φ relative to the screen
// (counter-clockwise positive in screen axes), the measured offset
// (h, v) is rotated by −φ into head axes before converting to Δ:
//
//   h' =  h·cos φ + v·sin φ
//   v' = −h·sin φ + v·cos φ
//
// EyeSample.headRollDeg is positive when the head tilts toward the user's
// right shoulder, which is clockwise in screen axes, so φ = −headRollDeg.
// The smoothed roll at confirmation is used. Raw and corrected values are
// both stored per trial; corrected values are reported.

import Foundation

nonisolated enum EyeSide: String, Codable, Sendable {
    case left
    case right

    var other: EyeSide { self == .left ? .right : .left }
}

nonisolated enum AlignmentAxis: String, Codable, Sendable, CaseIterable {
    /// Vertical line, dot moved horizontally: eso / exo.
    case horizontal
    /// Horizontal line, dot moved vertically: hyper L / R.
    case vertical
}

nonisolated enum HorizontalDeviation: String, Codable, Sendable {
    case eso
    case exo
    case none
}

nonisolated enum DissociatedAlignmentMath {

    /// Offsets smaller than this (Δ) are reported as "no measurable deviation".
    static let neutralZoneDiopters = 0.5

    /// Screen points → centimetres using the physical-scale calibration.
    static func offsetCm(points: Double, pointsPerMM: Double) -> Double? {
        guard pointsPerMM > 0, points.isFinite else { return nil }
        return points / pointsPerMM / 10
    }

    /// Prism dioptres for an offset (cm) seen from `distanceM` metres.
    static func prismDiopters(offsetCm: Double, distanceM: Double) -> Double? {
        guard distanceM > 0, offsetCm.isFinite else { return nil }
        return offsetCm / distanceM
    }

    /// Points → Δ in one step. `distanceCm` is the live ARKit viewing distance.
    static func prismDiopters(offsetPoints: Double, pointsPerMM: Double, distanceCm: Double) -> Double? {
        guard let cm = offsetCm(points: offsetPoints, pointsPerMM: pointsPerMM) else { return nil }
        return prismDiopters(offsetCm: cm, distanceM: distanceCm / 100)
    }

    /// Signed horizontal deviation in Δ, positive = eso, negative = exo.
    /// - Parameters:
    ///   - offsetRightPt: dot minus line along x, positive toward the viewer's right.
    ///   - dotEye: the eye that sees the dot.
    static func signedHorizontalDiopters(offsetRightPt: Double, dotEye: EyeSide,
                                         pointsPerMM: Double, distanceCm: Double) -> Double? {
        guard let d = prismDiopters(offsetPoints: offsetRightPt, pointsPerMM: pointsPerMM,
                                    distanceCm: distanceCm) else { return nil }
        // Right eye: nasal = viewer's left (−x) → eso. Left eye: nasal = +x → eso.
        return dotEye == .right ? -d : d
    }

    /// Signed vertical deviation in Δ, positive = RIGHT hyper (= left hypo),
    /// negative = LEFT hyper.
    /// - Parameter offsetUpPt: dot minus line along y, positive UP.
    static func signedVerticalDiopters(offsetUpPt: Double, dotEye: EyeSide,
                                       pointsPerMM: Double, distanceCm: Double) -> Double? {
        guard let d = prismDiopters(offsetPoints: offsetUpPt, pointsPerMM: pointsPerMM,
                                    distanceCm: distanceCm) else { return nil }
        // Dot-eye looking higher → that eye is hyper.
        return dotEye == .right ? d : -d
    }

    static func horizontalDeviation(signedDiopters: Double) -> HorizontalDeviation {
        if abs(signedDiopters) < neutralZoneDiopters { return .none }
        return signedDiopters > 0 ? .eso : .exo
    }

    /// The hyper eye for a signed vertical value, or nil inside the neutral zone.
    static func hyperEye(signedDiopters: Double) -> EyeSide? {
        if abs(signedDiopters) < neutralZoneDiopters { return nil }
        return signedDiopters > 0 ? .right : .left
    }

    /// Head roll relative to the screen, counter-clockwise positive in screen
    /// axes (x = viewer's right, y = up), from an EyeSample head roll
    /// (positive = head tilted toward the user's right shoulder).
    static func screenRollDeg(headRollDeg: Double) -> Double { -headRollDeg }

    /// Rotates a measured screen-axes offset (x = right, y = up) by −φ, where
    /// φ is the head roll relative to the screen (counter-clockwise
    /// positive), giving the offset in head axes.
    static func rollCorrectedOffset(x: Double, y: Double, screenRollDeg phi: Double) -> (x: Double, y: Double) {
        let r = EyeLabMath.radians(phi)
        let c = cos(r), s = sin(r)
        return (x * c + y * s, -x * s + y * c)
    }

    /// Random starting offset for the dot, in points: 4–12 mm either side.
    static func randomStartOffset<G: RandomNumberGenerator>(pointsPerMM: Double, using rng: inout G) -> Double {
        let mm = Double.random(in: 4...12, using: &rng)
        let sign: Double = Bool.random(using: &rng) ? 1 : -1
        return sign * mm * max(pointsPerMM, 1)
    }
}

// MARK: - Trials

nonisolated enum AlignmentBlock: String, Codable, Sendable {
    /// 40 cm.
    case far
    /// 25 cm, optional.
    case near

    var targetDistanceCm: Double { self == .far ? 40 : 25 }

    /// ±2 cm, |roll| ≤ 4° (preset in DistanceTiltLimits).
    var limits: DistanceTiltLimits { .dissociatedAlignment(targetCm: targetDistanceCm) }
}

nonisolated struct AlignmentTrial: Codable, Equatable, Sendable, Identifiable {
    var block: AlignmentBlock
    var axis: AlignmentAxis
    var index: Int
    var dotEye: EyeSide
    var startOffsetPt: Double
    /// Dot minus line when confirmed: +x = viewer's right, +y = up.
    var finalOffsetPt: Double
    var pointsPerMM: Double
    var distanceCmAtConfirm: Double
    /// Raw head roll of the confirming sample (EyeSample.headRollDeg).
    var rollAtConfirmDeg: Double
    var rollMeanDeg: Double?
    var rollSDDeg: Double?
    var durationS: Double
    /// Smoothed head roll (EyeSample convention) used for the roll
    /// correction; nil when no correction was applied.
    var rollUsedDeg: Double? = nil
    /// Offset after rotating into head axes (+x = right, +y = up), points.
    var correctedOffsetXPt: Double? = nil
    var correctedOffsetYPt: Double? = nil

    var id: String { "\(block.rawValue)-\(axis.rawValue)-\(index)" }

    var offsetCm: Double? {
        DissociatedAlignmentMath.offsetCm(points: finalOffsetPt, pointsPerMM: pointsPerMM)
    }

    /// The measured offset as a screen-axes vector (+x = right, +y = up).
    var measuredOffset: (x: Double, y: Double) {
        axis == .horizontal ? (finalOffsetPt, 0) : (0, finalOffsetPt)
    }

    /// Stores the roll-corrected offset for `headRollDeg` (smoothed head
    /// roll at confirmation, EyeSample convention).
    mutating func applyRollCorrection(headRollDeg: Double) {
        guard headRollDeg.isFinite else { return }
        let m = measuredOffset
        let corrected = DissociatedAlignmentMath.rollCorrectedOffset(
            x: m.x, y: m.y, screenRollDeg: DissociatedAlignmentMath.screenRollDeg(headRollDeg: headRollDeg))
        rollUsedDeg = headRollDeg
        correctedOffsetXPt = corrected.x
        correctedOffsetYPt = corrected.y
    }

    private func horizontalDiopters(_ offsetRightPt: Double) -> Double? {
        DissociatedAlignmentMath.signedHorizontalDiopters(
            offsetRightPt: offsetRightPt, dotEye: dotEye, pointsPerMM: pointsPerMM,
            distanceCm: distanceCmAtConfirm)
    }

    private func verticalDiopters(_ offsetUpPt: Double) -> Double? {
        DissociatedAlignmentMath.signedVerticalDiopters(
            offsetUpPt: offsetUpPt, dotEye: dotEye, pointsPerMM: pointsPerMM,
            distanceCm: distanceCmAtConfirm)
    }

    /// Signed Δ from the uncorrected screen offset: horizontal positive =
    /// eso, vertical positive = right hyper.
    var rawSignedDiopters: Double? {
        axis == .horizontal ? horizontalDiopters(finalOffsetPt) : verticalDiopters(finalOffsetPt)
    }

    /// Reported signed Δ along the trial's axis: roll-corrected when a
    /// correction was applied, else raw.
    var signedDiopters: Double? {
        guard let x = correctedOffsetXPt, let y = correctedOffsetYPt else { return rawSignedDiopters }
        return axis == .horizontal ? horizontalDiopters(x) : verticalDiopters(y)
    }

    /// Roll-corrected Δ across the trial's axis (vertical for a horizontal
    /// trial, horizontal for a vertical one). This only reflects the
    /// rotation of the one measured component; the dot is never moved
    /// along the other axis.
    var crossAxisDiopters: Double? {
        guard let x = correctedOffsetXPt, let y = correctedOffsetYPt else { return nil }
        return axis == .horizontal ? verticalDiopters(y) : horizontalDiopters(x)
    }
}

nonisolated struct AlignmentAxisSummary: Equatable, Sendable {
    var block: AlignmentBlock
    var axis: AlignmentAxis
    /// Roll-corrected mean / SD (reported).
    var meanDiopters: Double?
    var sdDiopters: Double?
    var trialCount: Int
    var meanRollDeg: Double?
    /// Mean of the uncorrected values, for comparison.
    var meanRawDiopters: Double? = nil

    var horizontalDeviation: HorizontalDeviation? {
        guard axis == .horizontal, let m = meanDiopters else { return nil }
        return DissociatedAlignmentMath.horizontalDeviation(signedDiopters: m)
    }

    var hyperEye: EyeSide? {
        guard axis == .vertical, let m = meanDiopters else { return nil }
        return DissociatedAlignmentMath.hyperEye(signedDiopters: m)
    }
}

nonisolated enum DissociatedAlignmentAnalysis {

    static func summary(_ trials: [AlignmentTrial], block: AlignmentBlock, axis: AlignmentAxis) -> AlignmentAxisSummary {
        let selected = trials.filter { $0.block == block && $0.axis == axis }
        let values = selected.compactMap(\.signedDiopters)
        return AlignmentAxisSummary(block: block, axis: axis,
                                    meanDiopters: EyeLabMath.mean(values),
                                    sdDiopters: EyeLabMath.standardDeviation(values),
                                    trialCount: values.count,
                                    meanRollDeg: EyeLabMath.mean(selected.compactMap(\.rollMeanDeg)),
                                    meanRawDiopters: EyeLabMath.mean(selected.compactMap(\.rawSignedDiopters)))
    }

    static func summaries(_ trials: [AlignmentTrial]) -> [AlignmentAxisSummary] {
        var result: [AlignmentAxisSummary] = []
        for block in [AlignmentBlock.far, .near] {
            for axis in AlignmentAxis.allCases {
                let s = summary(trials, block: block, axis: axis)
                if s.trialCount > 0 { result.append(s) }
            }
        }
        return result
    }

    /// Metrics stored with the run. Keys: align.<block>.<h|v>.<mean|sd>
    /// (roll-corrected), align.<block>.<h|v>.mean.raw (uncorrected),
    /// align.<block>.<h|v>.trial<n> (roll-corrected),
    /// align.<block>.<h|v>.trial<n>.<raw|cross|roll>, align.<block>.roll.
    static func metrics(_ trials: [AlignmentTrial]) -> [EyeLabMetric] {
        var metrics: [EyeLabMetric] = []
        for s in summaries(trials) {
            let prefix = "align.\(s.block.rawValue).\(s.axis == .horizontal ? "h" : "v")"
            if let m = s.meanDiopters {
                metrics.append(EyeLabMetric(key: "\(prefix).mean", value: m, unit: "Δ",
                                            isHeadline: s.block == .far))
            }
            if let raw = s.meanRawDiopters {
                metrics.append(EyeLabMetric(key: "\(prefix).mean.raw", value: raw, unit: "Δ"))
            }
            if let sd = s.sdDiopters {
                metrics.append(EyeLabMetric(key: "\(prefix).sd", value: sd, unit: "Δ"))
            }
            let trialsForAxis = trials.filter { $0.block == s.block && $0.axis == s.axis }
            for t in trialsForAxis {
                let trialKey = "\(prefix).trial\(t.index + 1)"
                if let d = t.signedDiopters {
                    metrics.append(EyeLabMetric(key: trialKey, value: d, unit: "Δ"))
                }
                if let raw = t.rawSignedDiopters {
                    metrics.append(EyeLabMetric(key: "\(trialKey).raw", value: raw, unit: "Δ"))
                }
                if let cross = t.crossAxisDiopters {
                    metrics.append(EyeLabMetric(key: "\(trialKey).cross", value: cross, unit: "Δ"))
                }
                if let roll = t.rollUsedDeg {
                    metrics.append(EyeLabMetric(key: "\(trialKey).roll", value: roll, unit: "°"))
                }
            }
        }
        for block in [AlignmentBlock.far, .near] {
            let rolls = trials.filter { $0.block == block }.compactMap(\.rollMeanDeg)
            if let m = EyeLabMath.mean(rolls) {
                metrics.append(EyeLabMetric(key: "align.\(block.rawValue).roll", value: m, unit: "°"))
            }
            let distances = trials.filter { $0.block == block }.map(\.distanceCmAtConfirm)
            if let d = EyeLabMath.mean(distances) {
                metrics.append(EyeLabMetric(key: "align.\(block.rawValue).distance", value: d, unit: "cm"))
            }
        }
        return metrics
    }

    /// Mean and SD of head roll over the tracked samples of one trial.
    static func rollStatistics(_ samples: [EyeSample]) -> (mean: Double?, sd: Double?) {
        let rolls = samples.filter { $0.faceDetected && $0.isTracked }.map(\.headRollDeg)
        return (EyeLabMath.mean(rolls), EyeLabMath.standardDeviation(rolls))
    }
}
