// HeadPostureMonitor.swift
// Visual Snow Solace
//
// Passive head-posture measurement. It never drives a test: every run that
// is saved through EyeLabRecorder gets mean / SD head roll, yaw and pitch
// computed from the samples recorded while the user was looking at a
// target (stimulus phase .record or .fixation, tracked, not blinking).
// The runs screen shows this "habitual tilt" per run and its trend
// across runs.
//
// Angles use the EyeSample convention (relative to facing the camera
// squarely, same signs as the Live sensor view). They describe head pose
// relative to the PHONE, so a tilted phone looks like a tilted head.

import Foundation

nonisolated struct HeadPostureSummary: Codable, Equatable, Sendable {
    var rollMeanDeg: Double
    var rollSDDeg: Double?
    var yawMeanDeg: Double
    var yawSDDeg: Double?
    var pitchMeanDeg: Double
    var pitchSDDeg: Double?
    var sampleCount: Int
}

nonisolated struct HeadPostureTrendPoint: Identifiable, Equatable, Sendable {
    var runId: UUID
    var date: Date
    var testId: String
    var posture: HeadPostureSummary

    var id: UUID { runId }
}

nonisolated enum HeadPostureMonitor {

    /// Phases in which the user is looking at a target.
    static let fixationPhases: Set<StimulusPhase> = [.record, .fixation]

    /// Fewer usable samples than this → no summary.
    static let minimumSamples = 10

    nonisolated enum Key {
        static let rollMean = "posture.roll.mean"
        static let rollSD = "posture.roll.sd"
        static let yawMean = "posture.yaw.mean"
        static let yawSD = "posture.yaw.sd"
        static let pitchMean = "posture.pitch.mean"
        static let pitchSD = "posture.pitch.sd"
        static let samples = "posture.samples"

        static let all = [rollMean, rollSD, yawMean, yawSD, pitchMean, pitchSD, samples]
    }

    static func summarize(_ samples: [EyeSample]) -> HeadPostureSummary? {
        let usable = samples.filter {
            $0.faceDetected && $0.isTracked && !$0.isBlinking && fixationPhases.contains($0.stimulus.phase)
        }
        guard usable.count >= minimumSamples else { return nil }
        let roll = usable.map(\.headRollDeg)
        let yaw = usable.map(\.headYawDeg)
        let pitch = usable.map(\.headPitchDeg)
        guard let rm = EyeLabMath.mean(roll), let ym = EyeLabMath.mean(yaw),
              let pm = EyeLabMath.mean(pitch) else { return nil }
        return HeadPostureSummary(rollMeanDeg: rm, rollSDDeg: EyeLabMath.standardDeviation(roll),
                                  yawMeanDeg: ym, yawSDDeg: EyeLabMath.standardDeviation(yaw),
                                  pitchMeanDeg: pm, pitchSDDeg: EyeLabMath.standardDeviation(pitch),
                                  sampleCount: usable.count)
    }

    static func metrics(_ s: HeadPostureSummary) -> [EyeLabMetric] {
        var m = [EyeLabMetric(key: Key.rollMean, value: s.rollMeanDeg, unit: "°"),
                 EyeLabMetric(key: Key.yawMean, value: s.yawMeanDeg, unit: "°"),
                 EyeLabMetric(key: Key.pitchMean, value: s.pitchMeanDeg, unit: "°")]
        if let v = s.rollSDDeg { m.append(EyeLabMetric(key: Key.rollSD, value: v, unit: "°")) }
        if let v = s.yawSDDeg { m.append(EyeLabMetric(key: Key.yawSD, value: v, unit: "°")) }
        if let v = s.pitchSDDeg { m.append(EyeLabMetric(key: Key.pitchSD, value: v, unit: "°")) }
        m.append(EyeLabMetric(key: Key.samples, value: Double(s.sampleCount), unit: ""))
        return m
    }

    /// Reads a summary back from stored metrics (nil for runs without one).
    static func summary(from metrics: [EyeLabMetric]) -> HeadPostureSummary? {
        func value(_ key: String) -> Double? { metrics.first { $0.key == key }?.value }
        guard let r = value(Key.rollMean), let y = value(Key.yawMean), let p = value(Key.pitchMean) else { return nil }
        return HeadPostureSummary(rollMeanDeg: r, rollSDDeg: value(Key.rollSD),
                                  yawMeanDeg: y, yawSDDeg: value(Key.yawSD),
                                  pitchMeanDeg: p, pitchSDDeg: value(Key.pitchSD),
                                  sampleCount: Int(value(Key.samples) ?? 0))
    }

    /// Adds (or replaces) the posture metrics of `run` from its own samples.
    static func attach(to run: inout EyeLabRun) {
        guard let summary = summarize(run.samples) else { return }
        run.metrics.removeAll { Key.all.contains($0.key) }
        run.metrics.append(contentsOf: metrics(summary))
    }

    /// Posture of every run that has one, oldest first.
    static func trend(_ runs: [EyeLabRunSummary]) -> [HeadPostureTrendPoint] {
        runs.compactMap { run in
            summary(from: run.metrics).map {
                HeadPostureTrendPoint(runId: run.id, date: run.date, testId: run.testId, posture: $0)
            }
        }
        .sorted { $0.date < $1.date }
    }

    /// Change in mean roll per run (least squares over run order).
    static func rollSlopePerRun(_ points: [HeadPostureTrendPoint]) -> Double? {
        EyeLabMath.linearSlope(xs: points.indices.map(Double.init), ys: points.map(\.posture.rollMeanDeg))
    }
}
