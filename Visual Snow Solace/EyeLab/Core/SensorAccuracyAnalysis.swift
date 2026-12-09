// SensorAccuracyAnalysis.swift
// Visual Snow Solace
//
// Layout and analysis for the 9-point sensor accuracy test. Pure functions
// over recorded EyeSamples; the SwiftUI view only drives timing.

import Foundation

// MARK: - Layout

nonisolated enum SensorAccuracyLayout {
    static let gridSize = 3
    static let repetitions = 2
    static let settleSeconds = 0.5
    static let recordSeconds = 1.5
    static let fixationSeconds = 10.0
    static let fixationTargetId = "center"

    /// 3×3 grid across `rect` (window points), row-major p0…p8. Points sit
    /// at 10 % / 50 % / 90 % of the rect, but at least `minInset` from its edges.
    static func gridPoints(x: Double, y: Double, width: Double, height: Double,
                           insetFraction: Double = 0.1, minInset: Double = 44) -> [Point2] {
        let ix = min(max(width * insetFraction, minInset), width / 2)
        let iy = min(max(height * insetFraction, minInset), height / 2)
        let xs = [x + ix, x + width / 2, x + width - ix]
        let ys = [y + iy, y + height / 2, y + height - iy]
        var points: [Point2] = []
        for row in ys {
            for col in xs { points.append(Point2(x: col, y: row)) }
        }
        return points
    }

    static func pointId(_ index: Int) -> String { "p\(index)" }

    /// Randomised presentation order: each repetition is an independent
    /// shuffle of all grid points.
    static func trialOrder<G: RandomNumberGenerator>(pointCount: Int = SensorAccuracyLayout.gridSize * SensorAccuracyLayout.gridSize,
                                                     repetitions: Int = SensorAccuracyLayout.repetitions,
                                                     using generator: inout G) -> [(repetition: Int, pointIndex: Int)] {
        var order: [(repetition: Int, pointIndex: Int)] = []
        for rep in 0..<repetitions {
            for index in Array(0..<pointCount).shuffled(using: &generator) {
                order.append((repetition: rep, pointIndex: index))
            }
        }
        return order
    }
}

// MARK: - Report

nonisolated enum SensorAccuracyVerdict: String, Codable, Sendable {
    /// Error around 1° or better and steady: worth trying BVD-style experiments.
    case promising
    /// 1–2°: only coarse experiments are realistic.
    case marginal
    /// Worse than 2°.
    case unlikely
    /// Too much data lost to judge.
    case insufficientData
}

nonisolated struct SensorAccuracyPointResult: Codable, Equatable, Sendable, Identifiable {
    var pointId: String
    var target: Point2
    var combined: EyeLabMetrics.GazeQuality
    var left: EyeLabMetrics.GazeQuality
    var right: EyeLabMetrics.GazeQuality
    var lostPercent: Double

    var id: String { pointId }
}

nonisolated struct SensorAccuracyReport: Codable, Equatable, Sendable {
    var points: [SensorAccuracyPointResult]
    var combined: EyeLabMetrics.GazeQuality
    var left: EyeLabMetrics.GazeQuality
    var right: EyeLabMetrics.GazeQuality
    /// Accuracy after the affine correction, evaluated on the data it was fitted to (optimistic).
    var correctedAccuracyDeg: Double?
    /// Fit on one repetition, evaluated on the other, averaged (honest estimate).
    var crossValidatedAccuracyDeg: Double?
    var correction: AffineCorrection?
    var lostPercent: Double
    var blinkPercent: Double
    var effectiveHz: Double?
    var nominalHz: Double
    var droppedFrames: Int
    var fixation: EyeLabMetrics.FixationStability?
    var vergenceMeanDeg: Double?
    /// SD of the vergence estimate during steady fixation: its noise floor.
    var vergenceSDDeg: Double?
    var meanDistanceCm: Double?

    /// Best honest estimate of the error a later test would see.
    var typicalErrorDeg: Double? { crossValidatedAccuracyDeg ?? combined.accuracyDeg }

    var verdict: SensorAccuracyVerdict {
        guard let error = typicalErrorDeg, lostPercent < 50 else { return .insufficientData }
        if error <= 1.0, (combined.precisionRMSDeg ?? .infinity) <= 0.5 { return .promising }
        if error <= 2.0 { return .marginal }
        return .unlikely
    }

    /// Flattened metrics for storage and the runs list.
    var metrics: [EyeLabMetric] {
        var m: [EyeLabMetric] = []
        func add(_ key: String, _ value: Double?, _ unit: String, headline: Bool = false) {
            guard let value, value.isFinite else { return }
            m.append(EyeLabMetric(key: key, value: value, unit: unit, isHeadline: headline))
        }
        add("typicalError", typicalErrorDeg, "°", headline: true)
        add("accuracy.combined", combined.accuracyDeg, "°", headline: true)
        add("precision.combined", combined.precisionRMSDeg, "°", headline: true)
        add("accuracy.left", left.accuracyDeg, "°")
        add("accuracy.right", right.accuracyDeg, "°")
        add("precision.left", left.precisionRMSDeg, "°")
        add("precision.right", right.precisionRMSDeg, "°")
        add("accuracy.corrected", correctedAccuracyDeg, "°")
        add("accuracy.crossValidated", crossValidatedAccuracyDeg, "°")
        add("lost", lostPercent, "%")
        add("blink", blinkPercent, "%")
        add("rate", effectiveHz, "Hz", headline: true)
        add("rate.nominal", nominalHz, "Hz")
        add("dropped", Double(droppedFrames), "")
        add("fixation.bcea", fixation?.bceaDeg2, "°²")
        add("fixation.sd", fixation?.sdCombinedDeg, "°")
        add("vergence.mean", vergenceMeanDeg, "°")
        add("vergence.sd", vergenceSDDeg, "°")
        add("distance.mean", meanDistanceCm, "cm")
        for p in points {
            add("point.\(p.pointId).accuracy", p.combined.accuracyDeg, "°")
            add("point.\(p.pointId).precision", p.combined.precisionRMSDeg, "°")
        }
        return m
    }
}

// MARK: - Analysis

nonisolated enum SensorAccuracyAnalysis {

    static func analyze(samples: [EyeSample], geometry: ScreenGeometry, nominalHz: Double) -> SensorAccuracyReport {
        let grid = samples.filter { $0.stimulus.phase == .record }
        let fixation = samples.filter { $0.stimulus.phase == .fixation }
        let analysed = grid + fixation

        // Per point.
        let pointIds = Array(Set(grid.compactMap(\.stimulus.targetId))).sorted()
        let points: [SensorAccuracyPointResult] = pointIds.compactMap { id in
            let s = grid.filter { $0.stimulus.targetId == id }
            guard let target = s.first?.stimulus.target else { return nil }
            return SensorAccuracyPointResult(
                pointId: id, target: target,
                combined: EyeLabMetrics.gazeQuality(s, geometry: geometry) { $0.gazeCombined },
                left: EyeLabMetrics.gazeQuality(s, geometry: geometry) { $0.gazeLeft },
                right: EyeLabMetrics.gazeQuality(s, geometry: geometry) { $0.gazeRight },
                lostPercent: EyeLabMetrics.lostPercent(s))
        }

        // Affine correction from per-trial mean gaze.
        let correction = fitCorrection(grid)
        let corrected = correction.flatMap { c in
            EyeLabMetrics.gazeQuality(grid, geometry: geometry) { $0.gazeCombined.map(c.apply) }.accuracyDeg
        }

        // Fixation segment.
        let fixationQuality = EyeLabMetrics.fixationStability(fixation, geometry: geometry) { $0.gazeCombined }
        let vergence = fixation
            .filter { $0.faceDetected && $0.isTracked && !$0.isBlinking }
            .compactMap(\.vergenceDeg)

        let timestamps = analysedTimestamps(samples)
        let tracked = analysed.filter { $0.faceDetected && $0.isTracked }

        return SensorAccuracyReport(
            points: points,
            combined: EyeLabMetrics.gazeQuality(grid, geometry: geometry) { $0.gazeCombined },
            left: EyeLabMetrics.gazeQuality(grid, geometry: geometry) { $0.gazeLeft },
            right: EyeLabMetrics.gazeQuality(grid, geometry: geometry) { $0.gazeRight },
            correctedAccuracyDeg: corrected,
            crossValidatedAccuracyDeg: crossValidatedAccuracy(grid, geometry: geometry),
            correction: correction,
            lostPercent: EyeLabMetrics.lostPercent(analysed),
            blinkPercent: EyeLabMetrics.blinkPercent(analysed),
            effectiveHz: EyeLabMetrics.effectiveRateHz(timestamps),
            nominalHz: nominalHz,
            droppedFrames: EyeLabMetrics.droppedFrames(timestamps, nominalRateHz: nominalHz),
            fixation: fixationQuality,
            vergenceMeanDeg: EyeLabMath.mean(vergence),
            vergenceSDDeg: EyeLabMath.standardDeviation(vergence),
            meanDistanceCm: EyeLabMath.mean(tracked.map(\.distanceCm)))
    }

    /// Every recorded frame (settle, idle and discarded trials included)
    /// forms one continuous stream, so gaps in it are genuine dropped frames.
    private static func analysedTimestamps(_ samples: [EyeSample]) -> [Double] {
        samples.map(\.frameTimestamp).sorted()
    }

    /// Mean gaze and target per trial (usable samples only).
    static func trialMeans(_ samples: [EyeSample]) -> [(repetition: Int?, measured: Point2, target: Point2)] {
        let byTrial = Dictionary(grouping: samples.filter { $0.isUsable && $0.stimulus.trialIndex != nil },
                                 by: { $0.stimulus.trialIndex! })
        return byTrial.keys.sorted().compactMap { key -> (repetition: Int?, measured: Point2, target: Point2)? in
            guard let s = byTrial[key] else { return nil }
            guard let target = s.first?.stimulus.target,
                  let mean = Point2.mean(s.compactMap(\.gazeCombined)) else { return nil }
            return (repetition: s.first?.stimulus.repetition, measured: mean, target: target)
        }
    }

    static func fitCorrection(_ samples: [EyeSample]) -> AffineCorrection? {
        let means = trialMeans(samples)
        return AffineCorrection.fit(measured: means.map(\.measured), target: means.map(\.target))
    }

    /// Fits the correction on one repetition and evaluates it on the other
    /// (and vice versa), returning the mean corrected accuracy.
    static func crossValidatedAccuracy(_ samples: [EyeSample], geometry: ScreenGeometry) -> Double? {
        let reps = Set(samples.compactMap(\.stimulus.repetition)).sorted()
        guard reps.count >= 2 else { return nil }
        var results: [Double] = []
        for held in reps {
            let train = samples.filter { $0.stimulus.repetition != held }
            let test = samples.filter { $0.stimulus.repetition == held }
            guard let c = fitCorrection(train),
                  let acc = EyeLabMetrics.gazeQuality(test, geometry: geometry, gaze: { $0.gazeCombined.map(c.apply) }).accuracyDeg
            else { continue }
            results.append(acc)
        }
        return EyeLabMath.mean(results)
    }
}
