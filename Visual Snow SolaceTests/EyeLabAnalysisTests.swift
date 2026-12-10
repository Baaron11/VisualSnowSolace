// EyeLabAnalysisTests.swift
// Visual Snow SolaceTests
//
// Synthetic-data tests for the Eye Lab test analyses: prism dioptre
// conversion and deviation direction (dissociated alignment), pursuit
// trajectories and pursuit gain / saccade candidates / symmetry indices,
// NPC pace and fatigue helpers, and passive head-posture summaries.

import simd
import XCTest
@testable import Visual_Snow_Solace

final class EyeLabAnalysisTests: XCTestCase {

    // MARK: - Prism dioptre conversion

    func testOffsetPointsToCentimetres() {
        // 60 pt at 6 pt/mm = 10 mm = 1 cm.
        XCTAssertEqual(DissociatedAlignmentMath.offsetCm(points: 60, pointsPerMM: 6)!, 1.0, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.offsetCm(points: -30, pointsPerMM: 6)!, -0.5, accuracy: 1e-12)
        XCTAssertNil(DissociatedAlignmentMath.offsetCm(points: 10, pointsPerMM: 0))
    }

    func testPrismDioptersIsCentimetresPerMetre() {
        // 1 cm at 1 m = 1 Δ; 1 cm at 40 cm = 2.5 Δ; 2 cm at 25 cm = 8 Δ.
        XCTAssertEqual(DissociatedAlignmentMath.prismDiopters(offsetCm: 1, distanceM: 1)!, 1, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.prismDiopters(offsetCm: 1, distanceM: 0.4)!, 2.5, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.prismDiopters(offsetCm: 2, distanceM: 0.25)!, 8, accuracy: 1e-12)
        XCTAssertNil(DissociatedAlignmentMath.prismDiopters(offsetCm: 1, distanceM: 0))
    }

    func testPrismDioptersFromPointsUsesLiveDistance() {
        // 60 pt @ 6 pt/mm = 1 cm. At 40 cm → 2.5 Δ, at 50 cm → 2 Δ.
        XCTAssertEqual(DissociatedAlignmentMath.prismDiopters(offsetPoints: 60, pointsPerMM: 6, distanceCm: 40)!, 2.5, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.prismDiopters(offsetPoints: 60, pointsPerMM: 6, distanceCm: 50)!, 2.0, accuracy: 1e-12)
    }

    func testHorizontalSignDependsOnWhichEyeSeesTheDot() {
        // Right eye sees the dot. Dot placed to the viewer's LEFT (nasal for
        // the right eye) → lines of sight cross in front of the screen → eso (+).
        let esoRight = DissociatedAlignmentMath.signedHorizontalDiopters(offsetRightPt: -60, dotEye: .right,
                                                                         pointsPerMM: 6, distanceCm: 40)!
        XCTAssertEqual(esoRight, 2.5, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.horizontalDeviation(signedDiopters: esoRight), .eso)

        let exoRight = DissociatedAlignmentMath.signedHorizontalDiopters(offsetRightPt: 60, dotEye: .right,
                                                                         pointsPerMM: 6, distanceCm: 40)!
        XCTAssertEqual(exoRight, -2.5, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.horizontalDeviation(signedDiopters: exoRight), .exo)

        // Left eye sees the dot: nasal is the viewer's right, so the sign flips.
        let esoLeft = DissociatedAlignmentMath.signedHorizontalDiopters(offsetRightPt: 60, dotEye: .left,
                                                                        pointsPerMM: 6, distanceCm: 40)!
        XCTAssertEqual(esoLeft, 2.5, accuracy: 1e-12)
    }

    func testVerticalSignGivesHyperEye() {
        // 30 pt @ 6 pt/mm = 0.5 cm, at 25 cm = 2 Δ.
        let rightHyper = DissociatedAlignmentMath.signedVerticalDiopters(offsetUpPt: 30, dotEye: .right,
                                                                         pointsPerMM: 6, distanceCm: 25)!
        XCTAssertEqual(rightHyper, 2.0, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.hyperEye(signedDiopters: rightHyper), .right)

        let leftHyper = DissociatedAlignmentMath.signedVerticalDiopters(offsetUpPt: 30, dotEye: .left,
                                                                        pointsPerMM: 6, distanceCm: 25)!
        XCTAssertEqual(leftHyper, -2.0, accuracy: 1e-12)
        XCTAssertEqual(DissociatedAlignmentMath.hyperEye(signedDiopters: leftHyper), .left)
    }

    func testNeutralZone() {
        XCTAssertEqual(DissociatedAlignmentMath.horizontalDeviation(signedDiopters: 0.3), HorizontalDeviation.none)
        XCTAssertEqual(DissociatedAlignmentMath.horizontalDeviation(signedDiopters: -0.49), HorizontalDeviation.none)
        XCTAssertNil(DissociatedAlignmentMath.hyperEye(signedDiopters: 0.2))
    }

    private func trial(_ axis: AlignmentAxis, _ index: Int, offset: Double, distance: Double = 40,
                       block: AlignmentBlock = .far) -> AlignmentTrial {
        AlignmentTrial(block: block, axis: axis, index: index, dotEye: .right,
                       startOffsetPt: 50, finalOffsetPt: offset, pointsPerMM: 6,
                       distanceCmAtConfirm: distance, rollAtConfirmDeg: 0.2,
                       rollMeanDeg: 0.5, rollSDDeg: 0.1, durationS: 5)
    }

    func testAlignmentSummaryMeanAndSD() {
        // Right eye sees the dot; leftward offsets of 48, 72, 96 pt at 40 cm
        // = 0.8, 1.2, 1.6 cm = 2, 3, 4 Δ eso.
        let trials = [trial(.horizontal, 0, offset: -48), trial(.horizontal, 1, offset: -72),
                      trial(.horizontal, 2, offset: -96)]
        let s = DissociatedAlignmentAnalysis.summary(trials, block: .far, axis: .horizontal)
        XCTAssertEqual(s.trialCount, 3)
        XCTAssertEqual(s.meanDiopters!, 3, accuracy: 1e-9)
        XCTAssertEqual(s.sdDiopters!, 1, accuracy: 1e-9)
        XCTAssertEqual(s.horizontalDeviation, .eso)
        XCTAssertEqual(s.meanRollDeg!, 0.5, accuracy: 1e-12)

        let keys = Set(DissociatedAlignmentAnalysis.metrics(trials).map(\.key))
        XCTAssertTrue(keys.isSuperset(of: ["align.far.h.mean", "align.far.h.sd", "align.far.h.trial1",
                                           "align.far.h.trial3", "align.far.roll", "align.far.distance"]))
        XCTAssertFalse(keys.contains("align.near.h.mean"))
    }

    // MARK: Roll correction

    func testRollCorrectedOffsetRotatesIntoHeadAxes() {
        // Head tilted 3° toward the right shoulder (headRollDeg = +3) is
        // clockwise in screen axes: φ = −3°, offset rotated by +3°.
        let phi = DissociatedAlignmentMath.screenRollDeg(headRollDeg: 3)
        XCTAssertEqual(phi, -3)
        let r = DissociatedAlignmentMath.rollCorrectedOffset(x: 60, y: 0, screenRollDeg: phi)
        let a = 3 * Double.pi / 180
        XCTAssertEqual(r.x, 60 * cos(a), accuracy: 1e-12)
        XCTAssertEqual(r.y, 60 * sin(a), accuracy: 1e-12)
        // Zero roll leaves the offset unchanged.
        let z = DissociatedAlignmentMath.rollCorrectedOffset(x: 12, y: -7, screenRollDeg: 0)
        XCTAssertEqual(z.x, 12, accuracy: 1e-12)
        XCTAssertEqual(z.y, -7, accuracy: 1e-12)
    }

    func testPureHorizontalOffsetAt3DegreesRoll() {
        // 60 pt at 6 pt/mm = 1 cm; at 40 cm that is 2.5 Δ. Right eye sees the
        // dot and it sits to the right of the line → exo: raw −2.5 Δ.
        let a = 3 * Double.pi / 180
        for (roll, crossSign) in [(3.0, 1.0), (-3.0, -1.0)] {
            var t = trial(.horizontal, 0, offset: 60)
            XCTAssertEqual(t.signedDiopters!, -2.5, accuracy: 1e-12, "uncorrected before applying")
            t.applyRollCorrection(headRollDeg: roll)

            XCTAssertEqual(t.rollUsedDeg, roll)
            XCTAssertEqual(t.rawSignedDiopters!, -2.5, accuracy: 1e-12)
            XCTAssertEqual(t.correctedOffsetXPt!, 60 * cos(a), accuracy: 1e-9)
            XCTAssertEqual(t.correctedOffsetYPt!, crossSign * 60 * sin(a), accuracy: 1e-9)
            // Reported (corrected) horizontal value: −2.5·cos 3° = −2.4966 Δ.
            XCTAssertEqual(t.signedDiopters!, -2.5 * cos(a), accuracy: 1e-9)
            // Vertical part revealed by the rotation: +2.5·sin 3° = 0.1308 Δ
            // (right eye higher) at +3° roll, the opposite at −3°.
            XCTAssertEqual(t.crossAxisDiopters!, crossSign * 2.5 * sin(a), accuracy: 1e-9)
        }
    }

    func testVerticalTrialRollCorrection() {
        // 30 pt up at 25 cm = 0.5 cm → 2 Δ right hyper when uncorrected.
        var t = trial(.vertical, 0, offset: 30, distance: 25)
        t.applyRollCorrection(headRollDeg: 3)
        let a = 3 * Double.pi / 180
        XCTAssertEqual(t.rawSignedDiopters!, 2, accuracy: 1e-12)
        XCTAssertEqual(t.signedDiopters!, 2 * cos(a), accuracy: 1e-9)
        // (0, 30) rotated by +3°: x = −30·sin 3° (left) → right eye sees the dot → eso.
        XCTAssertEqual(t.correctedOffsetXPt!, -30 * sin(a), accuracy: 1e-9)
        XCTAssertEqual(t.crossAxisDiopters!, 2 * sin(a), accuracy: 1e-9)
    }

    func testAlignmentMetricsReportCorrectedAndKeepRaw() {
        var trials = [trial(.horizontal, 0, offset: -48), trial(.horizontal, 1, offset: -72),
                      trial(.horizontal, 2, offset: -96)]
        for i in trials.indices { trials[i].applyRollCorrection(headRollDeg: 3) }
        let s = DissociatedAlignmentAnalysis.summary(trials, block: .far, axis: .horizontal)
        let c = cos(3 * Double.pi / 180)
        XCTAssertEqual(s.meanDiopters!, 3 * c, accuracy: 1e-9)
        XCTAssertEqual(s.meanRawDiopters!, 3, accuracy: 1e-9)

        let metrics = DissociatedAlignmentAnalysis.metrics(trials)
        let byKey = Dictionary(uniqueKeysWithValues: metrics.map { ($0.key, $0.value) })
        XCTAssertEqual(byKey["align.far.h.mean"]!, 3 * c, accuracy: 1e-9)
        XCTAssertEqual(byKey["align.far.h.mean.raw"]!, 3, accuracy: 1e-9)
        XCTAssertEqual(byKey["align.far.h.trial1"]!, 2 * c, accuracy: 1e-9)
        XCTAssertEqual(byKey["align.far.h.trial1.raw"]!, 2, accuracy: 1e-9)
        XCTAssertEqual(byKey["align.far.h.trial1.roll"]!, 3, accuracy: 1e-12)
        XCTAssertNotNil(byKey["align.far.h.trial1.cross"])
    }

    func testRandomStartOffsetRange() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let v = DissociatedAlignmentMath.randomStartOffset(pointsPerMM: 6, using: &rng)
            XCTAssertGreaterThanOrEqual(abs(v), 4 * 6 - 1e-9)
            XCTAssertLessThanOrEqual(abs(v), 12 * 6 + 1e-9)
        }
    }

    // MARK: - Pursuit trajectory

    func testLinearTrajectoryTiming() {
        let traj = PursuitTrajectory(path: .horizontal, speedDegPerSec: 10, amplitudeDeg: 5, cycles: 2)
        XCTAssertEqual(traj.cycleDuration, 2.0, accuracy: 1e-12) // 4 × 5° / 10°/s
        XCTAssertEqual(traj.duration, 4.0, accuracy: 1e-12)
        XCTAssertEqual(traj.angle(at: 0.25).x, 2.5, accuracy: 1e-9)
        XCTAssertEqual(traj.angle(at: 0.5).x, 5, accuracy: 1e-9)
        XCTAssertEqual(traj.angle(at: 1.0).x, 0, accuracy: 1e-9)
        XCTAssertEqual(traj.angle(at: 1.5).x, -5, accuracy: 1e-9)
        XCTAssertEqual(traj.angle(at: 0.5).y, 0, accuracy: 1e-12)
        XCTAssertEqual(traj.directionChangeTimes, [0, 0.5, 1.5, 2.5, 3.5])
    }

    func testTrajectoriesHaveConstantAngularSpeed() {
        for path in EyeLabPursuitPath.allCases {
            let traj = PursuitTrajectory(path: path, speedDegPerSec: 20, amplitudeDeg: 6, cycles: 1)
            let dt = 0.001
            var t = 0.05
            while t < traj.duration - 0.05 {
                let nearTurn = traj.directionChangeTimes.contains { abs($0 - t) < 0.01 }
                if !nearTurn || path == .figureEight {
                    let v = simd_length(traj.angle(at: t + dt) - traj.angle(at: t - dt)) / (2 * dt)
                    XCTAssertEqual(v, 20, accuracy: 0.5, "\(path) at t=\(t)")
                }
                t += 0.037
            }
        }
    }

    func testFittingAmplitudeStaysOnScreen() {
        // 3 cm half width at 40 cm: atan(0.85 × 3 / 40) ≈ 3.65°.
        let a = PursuitTrajectory.fittingAmplitude(path: .horizontal, halfWidthM: 0.03, halfHeightM: 0.07, distanceM: 0.4)
        XCTAssertEqual(a, EyeLabMath.degrees(atan(0.85 * 0.03 / 0.4)), accuracy: 1e-9)
        let traj = PursuitTrajectory(path: .figureEight, speedDegPerSec: 10,
                                     amplitudeDeg: PursuitTrajectory.fittingAmplitude(path: .figureEight, halfWidthM: 0.03,
                                                                                      halfHeightM: 0.07, distanceM: 0.4))
        var t = 0.0
        while t < traj.duration {
            let m = PursuitTrajectory.screenOffsetMeters(angle: traj.angle(at: t), distanceM: 0.4)
            XCTAssertLessThanOrEqual(abs(m.x), 0.03)
            XCTAssertLessThanOrEqual(abs(m.y), 0.07)
            t += 0.05
        }
    }

    // MARK: - Pursuit gain

    /// 60 Hz samples of `trajectory`, with each eye at `gain × target`
    /// (plus an optional per-eye extra displacement).
    private func syntheticPursuit(_ traj: PursuitTrajectory, leftGain: Double, rightGain: Double,
                                  leftExtra: (Double) -> SIMD2<Double> = { _ in .zero },
                                  blink: (Double) -> Bool = { _ in false }) -> [PursuitSample] {
        let n = Int(traj.duration * 60)
        return (0..<n).map { i in
            let t = Double(i) / 60
            let target = traj.angle(at: t)
            let blinking = blink(t)
            return PursuitSample(t: t, target: target,
                                 left: blinking ? target + SIMD2(30, 30) : target * leftGain + leftExtra(t),
                                 right: blinking ? target - SIMD2(30, 30) : target * rightGain,
                                 isBlinking: blinking)
        }
    }

    func testPursuitGainRecoversSyntheticGain() {
        let traj = PursuitTrajectory(path: .horizontal, speedDegPerSec: 10, amplitudeDeg: 8, cycles: 2)
        let samples = syntheticPursuit(traj, leftGain: 0.8, rightGain: 0.95)
        let result = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes)

        XCTAssertEqual(result.left.gain!, 0.8, accuracy: 0.01)
        XCTAssertEqual(result.right.gain!, 0.95, accuracy: 0.01)
        XCTAssertEqual(result.left.gainLeftward!, 0.8, accuracy: 0.01)
        XCTAssertEqual(result.left.gainRightward!, 0.8, accuracy: 0.01)
        XCTAssertEqual(result.left.saccadeCandidates, 0)
        XCTAssertEqual(result.right.saccadeCandidates, 0)
        XCTAssertGreaterThan(result.left.steadySamples, 100)
    }

    func testPursuitGainOnDiagonalAndFigureEight() {
        for path in [EyeLabPursuitPath.vertical, .diagonal, .figureEight] {
            let traj = PursuitTrajectory(path: path, speedDegPerSec: 20, amplitudeDeg: 8, cycles: 2)
            let samples = syntheticPursuit(traj, leftGain: 0.7, rightGain: 1.0)
            let result = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes)
            XCTAssertEqual(result.left.gain!, 0.7, accuracy: 0.03, "\(path)")
            XCTAssertEqual(result.right.gain!, 1.0, accuracy: 0.03, "\(path)")
        }
    }

    func testSteadyStateSkipsFirst300msAfterDirectionChange() {
        let traj = PursuitTrajectory(path: .horizontal, speedDegPerSec: 10, amplitudeDeg: 8, cycles: 1)
        // The eye does not move for 200 ms after each direction change, then
        // moves exactly with the target (velocity gain 1, permanent lag).
        // If the frozen samples were used the gain would drop well below 1;
        // the steady-state rule (skip 300 ms) must discard them.
        var samples = syntheticPursuit(traj, leftGain: 1, rightGain: 1)
        for i in samples.indices.dropFirst() {
            let t = samples[i].t
            let turn = traj.directionChangeTimes.filter { $0 <= t }.max() ?? 0
            let step = samples[i].target! - samples[i - 1].target!
            samples[i].left = samples[i - 1].left! + (t - turn < 0.2 ? .zero : step)
        }
        let result = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes)
        XCTAssertEqual(result.left.gain!, 1.0, accuracy: 0.03)

        var noSkip = PursuitAnalysisConfig()
        noSkip.steadyStateSkipS = 0
        noSkip.saccadeThresholdDegPerSec = 10_000
        let unfiltered = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes,
                                                              config: noSkip)
        XCTAssertLessThan(unfiltered.left.gain!, 0.9)
    }

    func testBlinksAreExcluded() {
        let traj = PursuitTrajectory(path: .horizontal, speedDegPerSec: 10, amplitudeDeg: 8, cycles: 2)
        let samples = syntheticPursuit(traj, leftGain: 0.85, rightGain: 0.85,
                                       blink: { t in (1.0...1.15).contains(t) || (4.2...4.35).contains(t) })
        let result = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes)
        XCTAssertEqual(result.left.gain!, 0.85, accuracy: 0.01)
        XCTAssertEqual(result.right.gain!, 0.85, accuracy: 0.01)
        XCTAssertEqual(result.left.saccadeCandidates, 0, "blink artefacts must not count as saccades")
    }

    func testCatchUpSaccadeCandidateIsDetectedAndMasked() {
        let traj = PursuitTrajectory(path: .horizontal, speedDegPerSec: 10, amplitudeDeg: 8, cycles: 2)
        // Left eye: gain 0.7 plus a 3° catch-up jump at t = 1.3 s (≈ 90°/s+).
        let samples = syntheticPursuit(traj, leftGain: 0.7, rightGain: 0.7,
                                       leftExtra: { t in t >= 1.3 ? SIMD2(3, 0) : .zero })
        var config = PursuitAnalysisConfig()
        config.saccadeMarginS = 0.1
        let result = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes,
                                                          config: config)
        XCTAssertEqual(result.left.saccadeCandidates, 1)
        XCTAssertEqual(result.right.saccadeCandidates, 0)
        XCTAssertEqual(result.left.gain!, 0.7, accuracy: 0.02)

        // A higher threshold ignores it.
        config.saccadeThresholdDegPerSec = 500
        let relaxed = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes,
                                                           config: config)
        XCTAssertEqual(relaxed.left.saccadeCandidates, 0)
    }

    func testTooFewSamplesGivesNoGain() {
        let traj = PursuitTrajectory(path: .horizontal, speedDegPerSec: 10, amplitudeDeg: 8, cycles: 1)
        let samples = Array(syntheticPursuit(traj, leftGain: 1, rightGain: 1).prefix(10))
        let result = SmoothPursuitAnalysis.analyzeSegment(samples, directionChangeTimes: traj.directionChangeTimes)
        XCTAssertNil(result.left.gain)
    }

    func testSymmetryIndex() {
        XCTAssertEqual(SmoothPursuitAnalysis.symmetryIndex(1, 1)!, 0, accuracy: 1e-12)
        XCTAssertEqual(SmoothPursuitAnalysis.symmetryIndex(0.8, 0.9)!, 100 * (-0.1) / 0.85, accuracy: 1e-9)
        XCTAssertEqual(SmoothPursuitAnalysis.symmetryIndex(4, 2)!, 100 * 2 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(SmoothPursuitAnalysis.symmetryIndex(0, 0)!, 0, accuracy: 1e-12)
        XCTAssertNil(SmoothPursuitAnalysis.symmetryIndex(nil, 1))
        XCTAssertNil(SmoothPursuitAnalysis.symmetryIndex(1, -1))
    }

    func testMovingAverageIsZeroPhaseOnRamp() {
        let ramp = (0..<20).map { SIMD2(Double($0), 0) }
        let smoothed = SmoothPursuitAnalysis.movingAverage(ramp, window: 5)
        for i in ramp.indices { XCTAssertEqual(smoothed[i].x, ramp[i].x, accuracy: 1e-12) }
    }

    // MARK: - NPC helpers

    func testApproachSpeedFromDistanceStream() {
        let times = (0..<30).map { Double($0) / 60 }
        let distances = times.map { 50 - 2.5 * $0 }
        XCTAssertEqual(NPCAnalysis.approachSpeed(times: times, distances: distances)!, 2.5, accuracy: 1e-9)
    }

    func testFatigueTrend() {
        XCTAssertTrue(NPCAnalysis.fatigueTrend(breaksCm: [8, 10, 12])!.worsened)
        XCTAssertFalse(NPCAnalysis.fatigueTrend(breaksCm: [8, 8.5, 8])!.worsened)
        XCTAssertNil(NPCAnalysis.fatigueTrend(breaksCm: [8]))
    }

    private func sample(t: Double, tracked: Bool = true, distance: Double = 40, roll: Double = 0,
                        yaw: Double = 0, pitch: Double = 0, phase: StimulusPhase = .record) -> EyeSample {
        var s = EyeSample.noFace(timestamp: t, receivedAt: t,
                                 stimulus: StimulusState(targetId: nil, target: nil, trialIndex: 0,
                                                         repetition: nil, phase: phase))
        s.faceDetected = tracked
        s.isTracked = tracked
        s.distanceCm = tracked ? distance : 0
        s.headRollDeg = roll
        s.headYawDeg = yaw
        s.headPitchDeg = pitch
        return s
    }

    func testLastTrackedDistanceFlagsSustainedLoss() {
        var samples: [EyeSample] = []
        for i in 0..<60 { samples.append(sample(t: Double(i) / 60, distance: 30 - Double(i) * 0.2)) }
        // Lost for 0.5 s after reaching 18.2 cm.
        for i in 60..<90 { samples.append(sample(t: Double(i) / 60, tracked: false)) }
        let r = NPCAnalysis.lastTrackedDistance(samples)
        XCTAssertTrue(r.lost)
        XCTAssertEqual(r.distanceCm!, 30 - 59 * 0.2, accuracy: 1e-9)

        let tap = NPCTapDistance(trackedCm: nil, lastTrackedCm: r.distanceCm)
        XCTAssertTrue(tap.isUpperBound)
        XCTAssertEqual(tap.effectiveCm!, r.distanceCm!, accuracy: 1e-12)
    }

    // MARK: - Head posture

    func testHeadPostureUsesOnlyFixationSamples() {
        var samples: [EyeSample] = []
        for i in 0..<40 {
            samples.append(sample(t: Double(i) / 60, roll: i.isMultiple(of: 2) ? 2 : 4, yaw: -1, pitch: 3))
        }
        // Idle samples with a very different posture must be ignored.
        for i in 40..<80 { samples.append(sample(t: Double(i) / 60, roll: 30, phase: .idle)) }
        let p = HeadPostureMonitor.summarize(samples)!
        XCTAssertEqual(p.sampleCount, 40)
        XCTAssertEqual(p.rollMeanDeg, 3, accuracy: 1e-12)
        XCTAssertEqual(p.yawMeanDeg, -1, accuracy: 1e-12)
        XCTAssertEqual(p.pitchMeanDeg, 3, accuracy: 1e-12)
        XCTAssertNotNil(p.rollSDDeg)

        let roundTrip = HeadPostureMonitor.summary(from: HeadPostureMonitor.metrics(p))!
        XCTAssertEqual(roundTrip.rollMeanDeg, p.rollMeanDeg, accuracy: 1e-12)
        XCTAssertEqual(roundTrip.sampleCount, 40)
    }

    func testHeadPostureTrendSlope() {
        let base = Date(timeIntervalSince1970: 0)
        let points = (0..<4).map { i in
            HeadPostureTrendPoint(runId: UUID(), date: base.addingTimeInterval(Double(i) * 86_400), testId: "x",
                                  posture: HeadPostureSummary(rollMeanDeg: 1 + 0.5 * Double(i), rollSDDeg: nil,
                                                              yawMeanDeg: 0, yawSDDeg: nil,
                                                              pitchMeanDeg: 0, pitchSDDeg: nil, sampleCount: 20))
        }
        XCTAssertEqual(HeadPostureMonitor.rollSlopePerRun(points)!, 0.5, accuracy: 1e-12)
    }
}
