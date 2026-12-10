// NPCAnalysis.swift
// Visual Snow Solace
//
// Pure math for the hybrid near point of convergence (NPC) test: approach
// speed from the live distance stream, the last distance at which the
// TrueDepth camera still tracked the face, vergence-vs-distance bins and
// a simple fatigue trend across repetitions.
//
// The user reports break ("Doubled") and recovery ("Single again") by
// tapping; ARKit supplies the distance at each tap. The TrueDepth camera
// often loses the face before a typical NPC is reached, so a tap made
// while tracking is lost is stored as an upper bound: "at or nearer than
// the last tracked distance".

import Foundation

nonisolated enum NPCPace {
    /// Comfortable approach speed band, cm/s.
    static let targetMinCmPerSec = 2.0
    static let targetMaxCmPerSec = 3.0
    /// Above this the user is asked to slow down.
    static let tooFastCmPerSec = 4.0
    /// Window over which the speed is estimated, seconds.
    static let windowS = 0.6
}

/// Distance recorded at one tap.
nonisolated struct NPCTapDistance: Codable, Equatable, Sendable {
    /// ARKit distance at the tap, when the face was tracked at that moment.
    var trackedCm: Double?
    /// Last tracked distance before the tap (used when `trackedCm` is nil).
    var lastTrackedCm: Double?

    /// True when the tap happened while the face was not tracked, so the
    /// real distance is at or nearer than `lastTrackedCm`.
    var isUpperBound: Bool { trackedCm == nil && lastTrackedCm != nil }

    /// Best available value (the tracked distance, else the upper bound).
    var effectiveCm: Double? { trackedCm ?? lastTrackedCm }
}

nonisolated struct NPCRepetition: Codable, Equatable, Sendable, Identifiable {
    var index: Int
    /// nil when the user reached the nose without the target doubling.
    var breakDistance: NPCTapDistance?
    var recoveryDistance: NPCTapDistance?
    /// Nearest distance tracked during the approach before tracking was
    /// lost for good (or the nearest tracked distance if it never was).
    var lastTrackedApproachCm: Double?
    /// True when tracking was lost during the approach.
    var trackingLost: Bool
    var meanApproachSpeedCmPerSec: Double?
    /// Fraction (0–1) of the approach spent faster than NPCPace.tooFastCmPerSec.
    var tooFastFraction: Double

    var id: Int { index }
    var reachedNoseWithoutBreak: Bool { breakDistance == nil }
}

nonisolated struct NPCVergencePoint: Identifiable, Equatable, Sendable {
    var distanceCm: Double
    var vergenceDeg: Double
    var count: Int
    var id: Double { distanceCm }
}

nonisolated struct NPCFatigueTrend: Equatable, Sendable {
    /// Change in break distance per repetition, cm (positive = receding = worse).
    var slopeCmPerRep: Double
    var firstToLastCm: Double
    var worsened: Bool
}

nonisolated enum NPCAnalysis {

    /// Speed toward the face (cm/s, positive when approaching) from a
    /// least-squares fit of distance against time over the last `window` s.
    static func approachSpeed(times: [Double], distances: [Double], window: Double = NPCPace.windowS) -> Double? {
        guard times.count == distances.count, let last = times.last else { return nil }
        var ts: [Double] = []
        var ds: [Double] = []
        for i in times.indices where last - times[i] <= window {
            ts.append(times[i])
            ds.append(distances[i])
        }
        guard ts.count >= 4, let slope = EyeLabMath.linearSlope(xs: ts, ys: ds) else { return nil }
        return -slope
    }

    /// Last tracked distance before tracking was lost for at least
    /// `sustainedLossS`, scanning in time order. If tracking was never lost,
    /// returns the nearest tracked distance and `lost == false`.
    static func lastTrackedDistance(_ samples: [EyeSample], sustainedLossS: Double = 0.25) -> (distanceCm: Double?, lost: Bool) {
        var lastTracked: Double?
        var lossStart: Double?
        var nearest: Double?
        for s in samples {
            if s.faceDetected && s.isTracked && s.distanceCm > 0 {
                if let start = lossStart, s.frameTimestamp - start >= sustainedLossS, lastTracked != nil {
                    return (lastTracked, true)
                }
                lossStart = nil
                lastTracked = s.distanceCm
                nearest = min(nearest ?? .infinity, s.distanceCm)
            } else if lossStart == nil {
                lossStart = s.frameTimestamp
            }
        }
        if let start = lossStart, let lastTime = samples.last?.frameTimestamp,
           lastTime - start >= sustainedLossS, lastTracked != nil {
            return (lastTracked, true)
        }
        return (nearest, false)
    }

    /// Mean and too-fast fraction of the approach speed over a sample stream.
    static func paceStatistics(_ samples: [EyeSample]) -> (mean: Double?, tooFastFraction: Double) {
        let tracked = samples.filter { $0.faceDetected && $0.isTracked && $0.distanceCm > 0 }
        guard tracked.count >= 4 else { return (nil, 0) }
        var speeds: [Double] = []
        var times: [Double] = []
        var distances: [Double] = []
        for s in tracked {
            times.append(s.frameTimestamp)
            distances.append(s.distanceCm)
            // Keep only the window to bound the work.
            while let first = times.first, s.frameTimestamp - first > NPCPace.windowS {
                times.removeFirst()
                distances.removeFirst()
            }
            if let v = approachSpeed(times: times, distances: distances) { speeds.append(v) }
        }
        guard !speeds.isEmpty else { return (nil, 0) }
        let fast = speeds.filter { $0 > NPCPace.tooFastCmPerSec }.count
        return (EyeLabMath.mean(speeds), Double(fast) / Double(speeds.count))
    }

    /// Mean vergence estimate in distance bins (tracked, non-blinking samples).
    static func vergenceByDistance(_ samples: [EyeSample], binCm: Double = 2) -> [NPCVergencePoint] {
        var bins: [Int: [Double]] = [:]
        for s in samples where s.faceDetected && s.isTracked && !s.isBlinking && s.distanceCm > 0 {
            guard let v = s.vergenceDeg, v.isFinite else { continue }
            bins[Int((s.distanceCm / binCm).rounded(.down)), default: []].append(v)
        }
        return bins.compactMap { key, values in
            EyeLabMath.mean(values).map {
                NPCVergencePoint(distanceCm: (Double(key) + 0.5) * binCm, vergenceDeg: $0, count: values.count)
            }
        }
        .sorted { $0.distanceCm < $1.distanceCm }
    }

    /// Whether the break point receded across repetitions. Worsened when
    /// the slope is at least 1 cm per repetition AND the last break is at
    /// least 2 cm farther than the first.
    static func fatigueTrend(breaksCm: [Double]) -> NPCFatigueTrend? {
        guard breaksCm.count >= 2, let first = breaksCm.first, let last = breaksCm.last,
              let slope = EyeLabMath.linearSlope(xs: breaksCm.indices.map(Double.init), ys: breaksCm) else { return nil }
        let delta = last - first
        return NPCFatigueTrend(slopeCmPerRep: slope, firstToLastCm: delta, worsened: slope >= 1 && delta >= 2)
    }

    static func metrics(_ reps: [NPCRepetition]) -> [EyeLabMetric] {
        var metrics: [EyeLabMetric] = []
        let breaks = reps.compactMap { $0.breakDistance?.effectiveCm }
        let recoveries = reps.compactMap { $0.recoveryDistance?.effectiveCm }
        if let m = EyeLabMath.mean(breaks) {
            metrics.append(EyeLabMetric(key: "npc.break.mean", value: m, unit: "cm", isHeadline: true))
        }
        if let sd = EyeLabMath.standardDeviation(breaks) {
            metrics.append(EyeLabMetric(key: "npc.break.sd", value: sd, unit: "cm"))
        }
        if let m = EyeLabMath.mean(recoveries) {
            metrics.append(EyeLabMetric(key: "npc.recovery.mean", value: m, unit: "cm", isHeadline: true))
        }
        if let sd = EyeLabMath.standardDeviation(recoveries) {
            metrics.append(EyeLabMetric(key: "npc.recovery.sd", value: sd, unit: "cm"))
        }
        let lastTracked = reps.compactMap(\.lastTrackedApproachCm)
        if let m = lastTracked.min() {
            metrics.append(EyeLabMetric(key: "npc.lastTracked", value: m, unit: "cm"))
        }
        for rep in reps {
            if let b = rep.breakDistance?.effectiveCm {
                metrics.append(EyeLabMetric(key: "npc.rep\(rep.index + 1).break", value: b, unit: "cm"))
            }
            if let r = rep.recoveryDistance?.effectiveCm {
                metrics.append(EyeLabMetric(key: "npc.rep\(rep.index + 1).recovery", value: r, unit: "cm"))
            }
        }
        metrics.append(EyeLabMetric(key: "npc.upperBounds",
                                    value: Double(reps.filter { $0.breakDistance?.isUpperBound == true || $0.recoveryDistance?.isUpperBound == true }.count),
                                    unit: ""))
        metrics.append(EyeLabMetric(key: "npc.noBreak", value: Double(reps.filter(\.reachedNoseWithoutBreak).count), unit: ""))
        if let trend = fatigueTrend(breaksCm: reps.compactMap { $0.breakDistance?.effectiveCm }) {
            metrics.append(EyeLabMetric(key: "npc.fatigue.slope", value: trend.slopeCmPerRep, unit: "cm"))
        }
        return metrics
    }
}
