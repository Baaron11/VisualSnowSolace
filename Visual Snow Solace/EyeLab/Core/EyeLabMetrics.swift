// EyeLabMetrics.swift
// Visual Snow Solace
//
// Eye-tracking quality metrics (accuracy, precision, fixation stability,
// sample rate) plus the distance/tilt guard rules. Pure functions over
// EyeSample arrays so they can be tested with synthetic data.

import Foundation
import simd

nonisolated enum EyeLabMetrics {

    // MARK: Angular geometry

    /// Visual angle (degrees) between two on-screen points as seen from
    /// `eye` (screen-frame metres).
    static func angularSeparationDeg(eye: SIMD3<Double>, _ a: Point2, _ b: Point2,
                                     geometry: ScreenGeometry) -> Double {
        let va = geometry.screenMeters(from: a) - eye
        let vb = geometry.screenMeters(from: b) - eye
        return EyeLabMath.angleBetweenDeg(va, vb)
    }

    /// Horizontal / vertical angle (degrees) of an on-screen point relative
    /// to the line of sight perpendicular to the screen from `eye`.
    static func angularPosition(eye: SIMD3<Double>, point: Point2,
                                geometry: ScreenGeometry) -> (x: Double, y: Double) {
        let m = geometry.screenMeters(from: point)
        let z = max(eye.z, 1e-6)
        return (EyeLabMath.degrees(atan2(m.x - eye.x, z)),
                EyeLabMath.degrees(atan2(m.y - eye.y, z)))
    }

    // MARK: Accuracy / precision

    nonisolated struct GazeQuality: Codable, Equatable, Sendable {
        /// Mean angular error between gaze and target, degrees.
        var accuracyDeg: Double?
        /// RMS of sample-to-sample angular distance, degrees.
        var precisionRMSDeg: Double?
        /// Samples that contributed to accuracy.
        var sampleCount: Int
    }

    /// Accuracy and precision for one gaze channel over `samples`.
    /// Only usable samples (tracked, not blinking, with a target and a gaze
    /// point on this channel) count. Precision only pairs samples that are
    /// adjacent in the original stream, so gaps are never bridged.
    static func gazeQuality(_ samples: [EyeSample],
                            geometry: ScreenGeometry,
                            gaze: (EyeSample) -> Point2?) -> GazeQuality {
        var errors: [Double] = []
        var squaredSteps: [Double] = []
        var previous: (point: Point2, eye: SIMD3<Double>)?

        for s in samples {
            guard s.faceDetected, s.isTracked, !s.isBlinking, let g = gaze(s) else {
                previous = nil
                continue
            }
            let eye = s.eyeMidpoint.simd
            if let target = s.stimulus.target {
                errors.append(angularSeparationDeg(eye: eye, g, target, geometry: geometry))
            }
            if let prev = previous {
                let step = angularSeparationDeg(eye: (eye + prev.eye) / 2, prev.point, g, geometry: geometry)
                squaredSteps.append(step * step)
            }
            previous = (g, eye)
        }

        let precision = EyeLabMath.mean(squaredSteps).map { sqrt($0) }
        return GazeQuality(accuracyDeg: EyeLabMath.mean(errors),
                           precisionRMSDeg: precision,
                           sampleCount: errors.count)
    }

    // MARK: Fixation stability

    nonisolated struct FixationStability: Codable, Equatable, Sendable {
        /// Bivariate contour ellipse area (68.2 %), deg².
        var bceaDeg2: Double
        var sdXDeg: Double
        var sdYDeg: Double
        /// sqrt(sdX² + sdY²).
        var sdCombinedDeg: Double
        var sampleCount: Int
    }

    /// k for the BCEA: P = 1 − e^(−k); k = 1.14 gives the 68.2 % ellipse.
    static let bceaK68 = 1.14

    /// BCEA = 2kπ·σx·σy·√(1−ρ²).
    static func bcea(xs: [Double], ys: [Double], k: Double = EyeLabMetrics.bceaK68) -> Double? {
        guard xs.count == ys.count, xs.count > 2,
              let sx = EyeLabMath.standardDeviation(xs),
              let sy = EyeLabMath.standardDeviation(ys),
              let mx = EyeLabMath.mean(xs), let my = EyeLabMath.mean(ys) else { return nil }
        let n = Double(xs.count)
        var cov = 0.0
        for i in xs.indices { cov += (xs[i] - mx) * (ys[i] - my) }
        cov /= (n - 1)
        let rho = (sx > 0 && sy > 0) ? cov / (sx * sy) : 0
        return 2 * k * .pi * sx * sy * sqrt(max(0, 1 - rho * rho))
    }

    static func fixationStability(_ samples: [EyeSample], geometry: ScreenGeometry,
                                  gaze: (EyeSample) -> Point2?) -> FixationStability? {
        var xs: [Double] = []
        var ys: [Double] = []
        for s in samples where s.faceDetected && s.isTracked && !s.isBlinking {
            guard let g = gaze(s) else { continue }
            let a = angularPosition(eye: s.eyeMidpoint.simd, point: g, geometry: geometry)
            xs.append(a.x)
            ys.append(a.y)
        }
        guard let area = bcea(xs: xs, ys: ys),
              let sx = EyeLabMath.standardDeviation(xs),
              let sy = EyeLabMath.standardDeviation(ys) else { return nil }
        return FixationStability(bceaDeg2: area, sdXDeg: sx, sdYDeg: sy,
                                 sdCombinedDeg: sqrt(sx * sx + sy * sy), sampleCount: xs.count)
    }

    // MARK: Data loss

    /// Percentage (0–100) of samples where tracking was lost or no gaze point exists.
    static func lostPercent(_ samples: [EyeSample]) -> Double {
        guard !samples.isEmpty else { return 0 }
        return 100 * Double(samples.filter(\.isLost).count) / Double(samples.count)
    }

    static func blinkPercent(_ samples: [EyeSample]) -> Double {
        guard !samples.isEmpty else { return 0 }
        return 100 * Double(samples.filter(\.isBlinking).count) / Double(samples.count)
    }

    // MARK: Sample rate

    /// Frames per second actually delivered over the span of `timestamps`.
    static func effectiveRateHz(_ timestamps: [Double]) -> Double? {
        guard timestamps.count > 1, let first = timestamps.first, let last = timestamps.last,
              last > first else { return nil }
        return Double(timestamps.count - 1) / (last - first)
    }

    /// Frames missing from `timestamps` given the camera's nominal rate:
    /// each gap of k nominal intervals counts k − 1 dropped frames.
    static func droppedFrames(_ timestamps: [Double], nominalRateHz: Double) -> Int {
        guard nominalRateHz > 0, timestamps.count > 1 else { return 0 }
        var dropped = 0
        for i in 1..<timestamps.count {
            dropped += droppedFrames(gap: timestamps[i] - timestamps[i - 1], nominalRateHz: nominalRateHz)
        }
        return dropped
    }

    static func droppedFrames(gap: Double, nominalRateHz: Double) -> Int {
        guard gap > 0, nominalRateHz > 0 else { return 0 }
        let intervals = Int((gap * nominalRateHz).rounded())
        return max(0, intervals - 1)
    }
}

// MARK: - Distance / tilt guard

nonisolated enum GuardStatus: String, Equatable, Sendable {
    case ok
    case noFace
    case tooClose
    case tooFar
    case tilted
}

/// Distance / head-roll limits a test enforces. Every limit used by the
/// Eye Lab is a preset here, so they can be tuned in one place.
///
/// Roll is checked against `EyeSample.guardRollDeg` (the smoothed roll)
/// with hysteresis: a violation starts when |roll| > maxRollDeg and only
/// clears once |roll| < maxRollDeg − rollHysteresisDeg.
nonisolated struct DistanceTiltLimits: Equatable, Sendable {
    var minCm: Double
    var maxCm: Double
    var maxRollDeg: Double

    // MARK: Presets (tune here)

    /// Gap between the roll that trips the guard and the roll that clears it.
    static let rollHysteresisDeg = 0.75

    /// Sensor accuracy test: ~40 cm, |roll| ≤ 5°.
    static let sensorAccuracy = DistanceTiltLimits(minCm: 35, maxCm: 45, maxRollDeg: 5)
    /// Smooth pursuit test: ~40 cm, |roll| ≤ 5°.
    static let smoothPursuit = DistanceTiltLimits(minCm: 35, maxCm: 45, maxRollDeg: 5)
    /// NPC: the distance changes throughout the test, so only roll is limited.
    static let npc = DistanceTiltLimits(minCm: 0, maxCm: .greatestFiniteMagnitude, maxRollDeg: 5)
    /// Dissociated alignment: target ± 2 cm, |roll| ≤ 4°. Smaller rolls are
    /// corrected in the analysis (DissociatedAlignmentMath.rollCorrectedOffset).
    static func dissociatedAlignment(targetCm: Double) -> DistanceTiltLimits {
        DistanceTiltLimits(minCm: targetCm - 2, maxCm: targetCm + 2, maxRollDeg: 4)
    }
    /// Default for tests that only declare a target distance: ± 5 cm, |roll| ≤ 5°.
    static func around(targetCm: Double) -> DistanceTiltLimits {
        DistanceTiltLimits(minCm: targetCm - 5, maxCm: targetCm + 5, maxRollDeg: 5)
    }
    /// Standard Eye Lab viewing setup: ~40 cm, phone level with the eyes.
    static let standard40cm = sensorAccuracy

    // MARK: Evaluation

    /// Roll above which the guard counts as tilted, given whether it was
    /// already tilted (hysteresis).
    func rollThreshold(wasTilted: Bool) -> Double {
        wasTilted ? max(0, maxRollDeg - Self.rollHysteresisDeg) : maxRollDeg
    }

    func isTilted(rollDeg: Double, wasTilted: Bool) -> Bool {
        let roll = abs(rollDeg)
        return wasTilted ? roll >= rollThreshold(wasTilted: true) : roll > maxRollDeg
    }

    /// Status of one sample. `wasTilted` enables the roll hysteresis; leave
    /// it false for a stateless check.
    func evaluate(_ sample: EyeSample?, wasTilted: Bool = false) -> GuardStatus {
        guard let s = sample, s.faceDetected, s.isTracked else { return .noFace }
        if s.distanceCm < minCm { return .tooClose }
        if s.distanceCm > maxCm { return .tooFar }
        if isTilted(rollDeg: s.guardRollDeg, wasTilted: wasTilted) { return .tilted }
        return .ok
    }
}

/// Stateful wrapper around DistanceTiltLimits that remembers whether the
/// roll was over the limit, so the roll hysteresis applies.
nonisolated struct GuardEvaluator: Equatable, Sendable {
    var limits: DistanceTiltLimits
    private(set) var isTilted = false
    private(set) var status: GuardStatus = .noFace

    init(limits: DistanceTiltLimits) {
        self.limits = limits
    }

    /// Evaluates the next sample and returns its (undebounced) status.
    @discardableResult
    mutating func update(_ sample: EyeSample?) -> GuardStatus {
        if let s = sample, s.faceDetected, s.isTracked {
            isTilted = limits.isTilted(rollDeg: s.guardRollDeg, wasTilted: isTilted)
        }
        status = limits.evaluate(sample, wasTilted: isTilted)
        return status
    }

    mutating func reset(limits: DistanceTiltLimits? = nil) {
        if let limits { self.limits = limits }
        isTilted = false
        status = .noFace
    }
}

// MARK: - Roll smoothing

/// Smooths head roll for guards and readouts: the median of the tracked
/// samples in the last `windowS` seconds (rejects single-frame spikes),
/// followed by an exponential moving average with time constant `tauS`
/// (removes the remaining jitter). Untracked samples are skipped; after a
/// gap longer than `resetGapS` the filter starts over.
nonisolated struct RollSmoother: Sendable {
    var windowS: Double = 0.25
    var tauS: Double = 0.15
    var resetGapS: Double = 0.5

    private(set) var value: Double?
    private var window: [(t: Double, roll: Double)] = []
    private var lastT: Double?

    init(windowS: Double = 0.25, tauS: Double = 0.15, resetGapS: Double = 0.5) {
        self.windowS = windowS
        self.tauS = tauS
        self.resetGapS = resetGapS
    }

    mutating func reset() {
        value = nil
        window = []
        lastT = nil
    }

    /// Feeds one sample and returns the smoothed roll (nil until the first
    /// tracked sample, and after a long tracking gap).
    @discardableResult
    mutating func add(rollDeg: Double, at t: Double, tracked: Bool) -> Double? {
        if let last = lastT, t - last > resetGapS || t < last { reset() }
        guard tracked, rollDeg.isFinite else { return value }
        window.append((t, rollDeg))
        while let first = window.first, t - first.t > windowS { window.removeFirst() }
        let median = EyeLabMath.median(window.map { $0.roll }) ?? rollDeg
        if let previous = value, let last = lastT {
            let dt = max(0, t - last)
            let alpha = tauS > 0 ? 1 - exp(-dt / tauS) : 1
            value = previous + alpha * (median - previous)
        } else {
            value = median
        }
        lastT = t
        return value
    }
}

/// Adds hysteresis so a single noisy frame neither pauses a test nor
/// resumes it: a violation must persist `violationDelay` seconds to count
/// and a clean signal `recoveryDelay` seconds to clear.
nonisolated struct GuardDebouncer: Equatable, Sendable {
    var violationDelay: Double = 0.3
    var recoveryDelay: Double = 0.5

    private(set) var isViolated = false
    private var pendingSince: Double?

    init(violationDelay: Double = 0.3, recoveryDelay: Double = 0.5) {
        self.violationDelay = violationDelay
        self.recoveryDelay = recoveryDelay
    }

    /// Feeds one status at time `t` (seconds) and returns the debounced state.
    @discardableResult
    mutating func update(status: GuardStatus, at t: Double) -> Bool {
        let wantsViolated = status != .ok
        if wantsViolated == isViolated {
            pendingSince = nil
            return isViolated
        }
        if let since = pendingSince {
            let delay = wantsViolated ? violationDelay : recoveryDelay
            if t - since >= delay {
                isViolated = wantsViolated
                pendingSince = nil
            }
        } else {
            pendingSince = t
        }
        return isViolated
    }
}
