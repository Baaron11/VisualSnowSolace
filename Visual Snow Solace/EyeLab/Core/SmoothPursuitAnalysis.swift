// SmoothPursuitAnalysis.swift
// Visual Snow Solace
//
// Pure math for the Eye Lab smooth pursuit test:
// - PursuitTrajectory: target paths (horizontal, vertical, diagonal,
//   figure-8) at a constant ANGULAR speed. Positions are angles from the
//   screen centre; the view converts them to points using the live viewing
//   distance (x = d·tan θ), so the angular speed stays constant when the
//   user drifts closer or farther.
// - SmoothPursuitAnalysis: per-eye pursuit gain over steady-state samples,
//   catch-up saccade *candidates* and left/right symmetry indices.
//
// All angles are degrees; x = viewer's right, y = up.

import Foundation
import simd

// MARK: - Trajectory

nonisolated enum EyeLabPursuitPath: String, Codable, Sendable, CaseIterable {
    case horizontal
    case vertical
    case diagonal
    case figureEight

    /// True when the path has a horizontal component (used for the
    /// leftward / rightward symmetry index).
    var hasHorizontalComponent: Bool { self != .vertical }
}

nonisolated struct PursuitTrajectory: Equatable, Sendable {
    let path: EyeLabPursuitPath
    let speedDegPerSec: Double
    /// Peak excursion along the path's main axis, degrees. Horizontal: x.
    /// Vertical: y. Diagonal: along the up-right diagonal. Figure-8: x, with
    /// half of it on y.
    let amplitudeDeg: Double
    let cycles: Int

    /// Cumulative arc length of the figure-8 (angle space), `tableSize + 1` entries.
    private let arcTable: [Double]
    private static let tableSize = 720

    init(path: EyeLabPursuitPath, speedDegPerSec: Double, amplitudeDeg: Double, cycles: Int = 2) {
        self.path = path
        self.speedDegPerSec = max(speedDegPerSec, 0.1)
        self.amplitudeDeg = max(amplitudeDeg, 0.1)
        self.cycles = max(cycles, 1)
        self.arcTable = path == .figureEight ? Self.makeArcTable(amplitude: max(amplitudeDeg, 0.1)) : []
    }

    /// Path length of one cycle, degrees.
    var cycleLengthDeg: Double {
        path == .figureEight ? (arcTable.last ?? 0) : 4 * amplitudeDeg
    }

    var cycleDuration: Double { cycleLengthDeg / speedDegPerSec }
    var duration: Double { cycleDuration * Double(cycles) }

    /// Times (s, from the segment start) at which the target reverses
    /// direction, including the start itself. For the figure-8 these are
    /// the loop tips, where the horizontal motion reverses.
    var directionChangeTimes: [Double] {
        var times: [Double] = [0]
        let period = cycleDuration
        for k in 0..<cycles {
            let base = Double(k) * period
            times.append(base + period / 4)
            times.append(base + 3 * period / 4)
        }
        return times.filter { $0 < duration }
    }

    /// Target position at `t` seconds, degrees from the screen centre.
    func angle(at t: Double) -> SIMD2<Double> {
        let clamped = min(max(t, 0), duration)
        let s = (clamped * speedDegPerSec).truncatingRemainder(dividingBy: max(cycleLengthDeg, 1e-9))
        let finished = clamped >= duration
        switch path {
        case .horizontal:
            return SIMD2(finished ? 0 : triangle(s), 0)
        case .vertical:
            return SIMD2(0, finished ? 0 : triangle(s))
        case .diagonal:
            let p = finished ? 0 : triangle(s)
            return SIMD2(p, p) / sqrt(2.0)
        case .figureEight:
            let u = finished ? 0 : parameter(forArcLength: s)
            return figureEight(u)
        }
    }

    /// Centre → +A → −A → centre.
    private func triangle(_ s: Double) -> Double {
        let a = amplitudeDeg
        if s < a { return s }
        if s < 3 * a { return 2 * a - s }
        return s - 4 * a
    }

    private func figureEight(_ u: Double) -> SIMD2<Double> {
        SIMD2(amplitudeDeg * sin(u), amplitudeDeg / 2 * sin(2 * u))
    }

    private static func makeArcTable(amplitude a: Double) -> [Double] {
        var table = [0.0]
        table.reserveCapacity(tableSize + 1)
        var previous = SIMD2<Double>(0, 0)
        for i in 1...tableSize {
            let u = 2 * Double.pi * Double(i) / Double(tableSize)
            let p = SIMD2(a * sin(u), a / 2 * sin(2 * u))
            table.append(table[i - 1] + simd_length(p - previous))
            previous = p
        }
        return table
    }

    /// Inverse of the arc-length table (binary search + linear interpolation),
    /// so the figure-8 is traversed at constant angular speed.
    private func parameter(forArcLength s: Double) -> Double {
        guard arcTable.count > 1 else { return 0 }
        var lo = 0
        var hi = arcTable.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if arcTable[mid] <= s { lo = mid } else { hi = mid }
        }
        let span = arcTable[hi] - arcTable[lo]
        let f = span > 0 ? (s - arcTable[lo]) / span : 0
        let step = 2 * Double.pi / Double(Self.tableSize)
        return (Double(lo) + f) * step
    }

    /// Largest amplitude (degrees) that keeps the path inside a screen of
    /// the given half extents (metres) at `distanceM`, capped at `maxDeg`.
    static func fittingAmplitude(path: EyeLabPursuitPath, halfWidthM: Double, halfHeightM: Double,
                                 distanceM: Double, margin: Double = 0.85, maxDeg: Double = 15) -> Double {
        guard distanceM > 0 else { return 1 }
        let ax = EyeLabMath.degrees(atan(margin * halfWidthM / distanceM))
        let ay = EyeLabMath.degrees(atan(margin * halfHeightM / distanceM))
        let fit: Double
        switch path {
        case .horizontal: fit = ax
        case .vertical: fit = ay
        case .diagonal: fit = min(ax, ay) * sqrt(2.0)
        case .figureEight: fit = min(ax, 2 * ay)
        }
        return max(0.5, min(fit, maxDeg))
    }

    /// Angle (degrees) → offset on the screen plane (metres) at `distanceM`.
    static func screenOffsetMeters(angle: SIMD2<Double>, distanceM: Double) -> SIMD2<Double> {
        SIMD2(distanceM * tan(EyeLabMath.radians(angle.x)),
              distanceM * tan(EyeLabMath.radians(angle.y)))
    }
}

// MARK: - Analysis input / output

/// One frame of pursuit data in angle space (degrees from the screen
/// centre as seen from the eyes). `t` is seconds from the segment start.
nonisolated struct PursuitSample: Equatable, Sendable {
    var t: Double
    var target: SIMD2<Double>?
    var left: SIMD2<Double>?
    var right: SIMD2<Double>?
    var isBlinking: Bool
}

nonisolated struct PursuitAnalysisConfig: Equatable, Sendable {
    /// Eye speed above which a run of samples counts as a saccade candidate.
    var saccadeThresholdDegPerSec: Double = 40
    /// Samples this soon after a direction change are not steady state.
    var steadyStateSkipS: Double = 0.3
    /// Centred moving-average window (samples) used for gain velocities.
    var smoothingWindow: Int = 5
    /// Lighter smoothing for saccade detection, so short spikes survive.
    var saccadeSmoothingWindow: Int = 3
    /// Samples within this time of a blink are excluded.
    var blinkMarginS: Double = 0.1
    /// Samples within this time of a saccade candidate are excluded from gain.
    var saccadeMarginS: Double = 0.05
    /// Gaps longer than this split the signal (no differentiation across them).
    var maxGapS: Double = 0.05
    /// Fewer steady-state samples than this → no gain reported.
    var minSteadySamples: Int = 8
}

nonisolated struct PursuitEyeResult: Codable, Equatable, Sendable {
    /// Eye velocity along the target direction / target speed.
    var gain: Double?
    /// Horizontal gain while the target moved to the viewer's right / left.
    var gainRightward: Double?
    var gainLeftward: Double?
    var saccadeCandidates: Int
    var steadySamples: Int
}

nonisolated struct PursuitSegmentResult: Codable, Equatable, Sendable {
    var left: PursuitEyeResult
    var right: PursuitEyeResult
}

// MARK: - Analysis

nonisolated enum SmoothPursuitAnalysis {

    /// (a − b) / mean(a, b) × 100. 0 when both are 0, nil when undefined.
    static func symmetryIndex(_ a: Double?, _ b: Double?) -> Double? {
        guard let a, let b else { return nil }
        if a == 0 && b == 0 { return 0 }
        let mean = (a + b) / 2
        guard abs(mean) > 1e-9 else { return nil }
        return 100 * (a - b) / mean
    }

    static func analyzeSegment(_ samples: [PursuitSample], directionChangeTimes: [Double],
                               config: PursuitAnalysisConfig = PursuitAnalysisConfig()) -> PursuitSegmentResult {
        PursuitSegmentResult(left: analyzeEye(samples, eye: \.left, directionChangeTimes: directionChangeTimes, config: config),
                             right: analyzeEye(samples, eye: \.right, directionChangeTimes: directionChangeTimes, config: config))
    }

    static func analyzeEye(_ samples: [PursuitSample], eye: KeyPath<PursuitSample, SIMD2<Double>?>,
                           directionChangeTimes: [Double], config: PursuitAnalysisConfig) -> PursuitEyeResult {
        let sorted = samples.sorted { $0.t < $1.t }
        let blinkTimes = sorted.filter(\.isBlinking).map(\.t)

        // 1. Valid samples: eye and target present, no blink nearby.
        var valid = sorted.map { s -> Bool in
            guard !s.isBlinking, s[keyPath: eye] != nil, s.target != nil else { return false }
            return !blinkTimes.contains { abs($0 - s.t) <= config.blinkMarginS }
        }
        // Also reject non-finite values.
        for i in sorted.indices where valid[i] {
            let e = sorted[i][keyPath: eye]!, tg = sorted[i].target!
            if !(e.x.isFinite && e.y.isFinite && tg.x.isFinite && tg.y.isFinite) { valid[i] = false }
        }

        // 2. Contiguous runs (no invalid sample, no long gap).
        let runs = contiguousRuns(sorted, valid: valid, maxGap: config.maxGapS)

        var numerator = 0.0, denominator = 0.0, steady = 0
        var rightNum = 0.0, rightDen = 0.0, rightCount = 0
        var leftNum = 0.0, leftDen = 0.0, leftCount = 0
        var saccadeCount = 0

        for run in runs where run.count >= 3 {
            let times = run.map { sorted[$0].t }
            let eyePos = run.map { sorted[$0][keyPath: eye]! }
            let targetPos = run.map { sorted[$0].target! }

            let eyeVel = velocities(movingAverage(eyePos, window: config.smoothingWindow), times: times)
            let targetVel = velocities(movingAverage(targetPos, window: config.smoothingWindow), times: times)
            let fastVel = velocities(movingAverage(eyePos, window: config.saccadeSmoothingWindow), times: times)

            // 3. Saccade candidates: runs of samples above the speed threshold.
            var saccadeTimes: [Double] = []
            var inSaccade = false
            for i in run.indices {
                let fast = simd_length(fastVel[i]) > config.saccadeThresholdDegPerSec
                if fast {
                    saccadeTimes.append(times[i])
                    if !inSaccade { saccadeCount += 1 }
                }
                inSaccade = fast
            }

            // 4. Gain over steady-state, saccade-free samples.
            for i in run.indices {
                let t = times[i]
                let sinceChange = t - (directionChangeTimes.filter { $0 <= t }.max() ?? 0)
                guard sinceChange >= config.steadyStateSkipS else { continue }
                guard !saccadeTimes.contains(where: { abs($0 - t) <= config.saccadeMarginS }) else { continue }
                let vt = targetVel[i]
                let speed = simd_length(vt)
                guard speed > 1e-6 else { continue }
                let ve = eyeVel[i]
                numerator += simd_dot(ve, vt) / speed
                denominator += speed
                steady += 1
                // Directional (horizontal component only, clearly moving sideways).
                if vt.x > 0.3 * speed {
                    rightNum += ve.x; rightDen += vt.x; rightCount += 1
                } else if vt.x < -0.3 * speed {
                    leftNum += ve.x; leftDen += vt.x; leftCount += 1
                }
            }
        }

        let enough = config.minSteadySamples
        return PursuitEyeResult(
            gain: steady >= enough && denominator > 0 ? numerator / denominator : nil,
            gainRightward: rightCount >= enough && abs(rightDen) > 0 ? rightNum / rightDen : nil,
            gainLeftward: leftCount >= enough && abs(leftDen) > 0 ? leftNum / leftDen : nil,
            saccadeCandidates: saccadeCount,
            steadySamples: steady)
    }

    // MARK: Signal helpers

    /// Index runs of consecutive valid samples with no gap above `maxGap`.
    static func contiguousRuns(_ samples: [PursuitSample], valid: [Bool], maxGap: Double) -> [[Int]] {
        var runs: [[Int]] = []
        var current: [Int] = []
        for i in samples.indices {
            guard valid[i] else {
                if !current.isEmpty { runs.append(current); current = [] }
                continue
            }
            if let last = current.last, samples[i].t - samples[last].t > maxGap {
                runs.append(current)
                current = []
            }
            current.append(i)
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }

    /// Centred moving average (low-pass). The window shrinks symmetrically
    /// at the ends so no phase shift is introduced.
    static func movingAverage(_ values: [SIMD2<Double>], window: Int) -> [SIMD2<Double>] {
        let half = max(window, 1) / 2
        guard half > 0, values.count > 2 else { return values }
        return values.indices.map { i in
            let h = min(half, i, values.count - 1 - i)
            var sum = SIMD2<Double>(0, 0)
            for j in (i - h)...(i + h) { sum += values[j] }
            return sum / Double(2 * h + 1)
        }
    }

    /// Central differences (one-sided at the ends), degrees per second.
    static func velocities(_ values: [SIMD2<Double>], times: [Double]) -> [SIMD2<Double>] {
        let n = values.count
        guard n > 1 else { return Array(repeating: SIMD2(0, 0), count: n) }
        return (0..<n).map { i in
            let a = max(i - 1, 0), b = min(i + 1, n - 1)
            let dt = times[b] - times[a]
            return dt > 0 ? (values[b] - values[a]) / dt : SIMD2(0, 0)
        }
    }

    // MARK: EyeSample conversion

    /// Converts recorded samples of one segment into angle space. Each
    /// eye's projected gaze point and the target are expressed as angles
    /// from the eye midpoint, so head movement is accounted for.
    /// - Parameter startTime: CACurrentMediaTime() when the segment began.
    static func pursuitSamples(_ eyeSamples: [EyeSample], trialIndex: Int, startTime: Double,
                               geometry: ScreenGeometry) -> [PursuitSample] {
        let selected = eyeSamples.filter { $0.stimulus.trialIndex == trialIndex && $0.stimulus.phase == .record }
        guard let first = selected.first else { return [] }
        // Use the regular camera clock, anchored to the segment start.
        let offset = (first.receivedAt - startTime) - first.frameTimestamp
        return selected.map { s in
            let tracked = s.faceDetected && s.isTracked
            let eye = s.eyeMidpoint.simd
            func angle(_ p: Point2?) -> SIMD2<Double>? {
                guard tracked, let p, eye.z > 0 else { return nil }
                let a = EyeLabMetrics.angularPosition(eye: eye, point: p, geometry: geometry)
                return SIMD2(a.x, a.y)
            }
            return PursuitSample(t: s.frameTimestamp + offset,
                                 target: angle(s.stimulus.target),
                                 left: angle(s.gazeLeft),
                                 right: angle(s.gazeRight),
                                 isBlinking: s.isBlinking)
        }
    }
}
