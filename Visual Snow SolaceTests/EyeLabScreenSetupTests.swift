// EyeLabScreenSetupTests.swift
// Visual Snow SolaceTests
//
// Unit tests for per-screen setup: the camera mounting rotation (synthetic
// poses rotated about the camera z axis must give the same results after
// correction), 90° snapping / detection from noisy roll, roll smoothing and
// guard hysteresis, camera-position resolution and the scale-calibration
// math.

import simd
import XCTest
@testable import Visual_Snow_Solace

final class EyeLabScreenSetupTests: XCTestCase {

    // 400 × 800 pt portrait screen, 6 pt/mm, camera at the top centre.
    private func geometry(mounting: Int?) -> ScreenGeometry {
        ScreenGeometry(widthPt: 400, heightPt: 800,
                       pointsPerMeter: 6000, scaleSource: .userCalibrated,
                       cameraPositionPt: Point2(x: 200, y: 0),
                       orientation: .portrait,
                       cameraMountingRotationDeg: mounting,
                       cameraPositionSource: .user)
    }

    // MARK: - Synthetic poses

    private func toFloat(_ m: simd_double4x4) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1),
                                SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3)))
    }

    /// Rigid transform whose +z axis points along `forward`.
    private func transform(position: SIMD3<Float>, forward: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(forward)
        let x = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), z))
        let y = simd_cross(z, x)
        return simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(position, 1)))
    }

    /// A face ~40 cm in front of the screen with some yaw / pitch / roll,
    /// eyes converging on a point slightly off-centre. Given in
    /// display-aligned camera space; `cameraFromWorld` is what ARKit would
    /// report for a camera whose axes are rotated by `mountingDeg`:
    /// Rz(m) · (display-aligned view matrix).
    private func frame(mountingDeg: Double, rollDeg: Double = 7) -> RawFaceFrame {
        // Display-aligned view matrix (world ≠ camera: a small translation).
        let displayFromWorld = simd_double4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0),
                                                        SIMD4(0.01, -0.02, 0.03, 1)))
        let arkitFromWorld = CameraMounting.rotationZ(degrees: mountingDeg) * displayFromWorld

        // Face pose in display-aligned camera space (camera +z is into the
        // device, so the face sits at negative z).
        let rotation = EyeLabMath.rotationYXZ(yawDeg: 10, pitchDeg: -5, rollDeg: rollDeg)
        var cameraFromFace = simd_double4x4(diagonal: SIMD4(1, 1, 1, 1))
        cameraFromFace.columns.0 = SIMD4(rotation.columns.0, 0)
        cameraFromFace.columns.1 = SIMD4(rotation.columns.1, 0)
        cameraFromFace.columns.2 = SIMD4(rotation.columns.2, 0)
        cameraFromFace.columns.3 = SIMD4(0.01, -0.06, -0.4, 1)
        let worldFromFace = displayFromWorld.inverse * cameraFromFace

        let leftPos = SIMD3<Float>(0.03, 0, 0)
        let rightPos = SIMD3<Float>(-0.03, 0, 0)
        let target = SIMD3<Float>(0.02, -0.01, 0.38)
        return RawFaceFrame(
            timestamp: 1, receivedAt: 1,
            cameraFromWorld: [.portrait: toFloat(arkitFromWorld)],
            face: RawFace(worldFromFace: toFloat(worldFromFace),
                          faceFromLeftEye: transform(position: leftPos, forward: target - leftPos),
                          faceFromRightEye: transform(position: rightPos, forward: target - rightPos),
                          lookAtPoint: target, isTracked: true, blinkLeft: 0, blinkRight: 0))
    }

    private func build(_ raw: RawFaceFrame, mounting: Int?) -> EyeSample {
        EyeSampleBuilder.build(raw: raw, geometry: geometry(mounting: mounting), stimulus: .idle,
                               correction: nil, flipHorizontal: false)
    }

    private func assertSameMeasurement(_ a: EyeSample, _ b: EyeSample, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.headRollDeg, b.headRollDeg, accuracy: 1e-3, "roll", file: file, line: line)
        XCTAssertEqual(a.headYawDeg, b.headYawDeg, accuracy: 1e-3, "yaw", file: file, line: line)
        XCTAssertEqual(a.headPitchDeg, b.headPitchDeg, accuracy: 1e-3, "pitch", file: file, line: line)
        XCTAssertEqual(a.vergenceDeg ?? .nan, b.vergenceDeg ?? .nan, accuracy: 1e-3, "vergence", file: file, line: line)
        XCTAssertEqual(a.distanceCm, b.distanceCm, accuracy: 1e-3, "distance", file: file, line: line)
        XCTAssertEqual(a.gazeCombined?.x ?? .nan, b.gazeCombined?.x ?? .nan, accuracy: 0.05, "gaze x", file: file, line: line)
        XCTAssertEqual(a.gazeCombined?.y ?? .nan, b.gazeCombined?.y ?? .nan, accuracy: 0.05, "gaze y", file: file, line: line)
        XCTAssertEqual(a.eyeMidpoint.x, b.eyeMidpoint.x, accuracy: 1e-5, "midpoint x", file: file, line: line)
        XCTAssertEqual(a.eyeMidpoint.y, b.eyeMidpoint.y, accuracy: 1e-5, "midpoint y", file: file, line: line)
        XCTAssertEqual(a.eyeMidpoint.z, b.eyeMidpoint.z, accuracy: 1e-5, "midpoint z", file: file, line: line)
    }

    // MARK: - Mounting rotation

    func testRotated90PoseMatchesUnrotatedAfterCorrection() {
        let reference = build(frame(mountingDeg: 0), mounting: nil)
        XCTAssertEqual(reference.headRollDeg, 7, accuracy: 1e-3)
        XCTAssertNotNil(reference.gazeCombined)
        XCTAssertNotNil(reference.vergenceDeg)

        let rotatedRaw = frame(mountingDeg: 90)
        // Uncorrected, the whole pose is off by a quarter turn: roll reads
        // ≈ 90° + 7° (≈ 97.9° here, as yaw and pitch couple in slightly).
        let uncorrected = build(rotatedRaw, mounting: nil)
        XCTAssertEqual(uncorrected.headRollDeg, 97, accuracy: 2)

        let corrected = build(rotatedRaw, mounting: 90)
        assertSameMeasurement(reference, corrected)
    }

    func testAllQuarterTurnsCorrectBackToTheReference() {
        let reference = build(frame(mountingDeg: 0), mounting: nil)
        for m in [90, 180, 270] {
            let corrected = build(frame(mountingDeg: Double(m)), mounting: m)
            assertSameMeasurement(reference, corrected)
        }
        // −90° is stored as 270°.
        assertSameMeasurement(reference, build(frame(mountingDeg: -90), mounting: 270))
    }

    func testVergenceAndDistanceAreRotationInvariantEvenUncorrected() {
        let reference = build(frame(mountingDeg: 0), mounting: nil)
        let uncorrected = build(frame(mountingDeg: 90), mounting: nil)
        XCTAssertEqual(reference.vergenceDeg ?? .nan, uncorrected.vergenceDeg ?? .nan, accuracy: 1e-3)
        XCTAssertEqual(reference.distanceCm, uncorrected.distanceCm, accuracy: 1e-3)
    }

    func testZeroMountingIsIdentity() {
        let m = simd_double4x4(columns: (SIMD4(0, 1, 0, 0), SIMD4(-1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(1, 2, 3, 1)))
        XCTAssertEqual(CameraMounting.correctedCameraFromWorld(m, mountingDeg: 0), m)
        XCTAssertEqual(geometry(mounting: nil).appliedMountingRotationDeg, 0)
    }

    // MARK: - Snapping

    func testSnapToQuarterTurns() {
        XCTAssertEqual(CameraMounting.snap(89.3), 90)
        XCTAssertEqual(CameraMounting.snap(-91), 270)
        XCTAssertEqual(CameraMounting.snap(178), 180)
        XCTAssertEqual(CameraMounting.snap(-179), 180)
        XCTAssertEqual(CameraMounting.snap(44), 0)
        XCTAssertEqual(CameraMounting.snap(46), 90)
        XCTAssertEqual(CameraMounting.snap(359), 0)
        XCTAssertEqual(CameraMounting.snap(-3), 0)
        XCTAssertEqual(CameraMounting.normalized(-90), 270)
        XCTAssertEqual(CameraMounting.normalized(450), 90)
        for value in [-725.0, -90, 13, 95, 271, 1000] {
            XCTAssertTrue(CameraMounting.allowedDegrees.contains(CameraMounting.snap(value)))
        }
    }

    // MARK: - Detection

    /// Deterministic pseudo-random noise in −1…1.
    private struct Noise {
        var state: UInt64 = 0x9E3779B97F4A7C15
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    /// Feeds ~60 Hz samples of `center + noise` until the detector decides.
    private func detect(center: Double, noiseDeg: Double, outlierEvery: Int = 0,
                        untrackedEvery: Int = 0) -> CameraMountingDetector.Result {
        var detector = CameraMountingDetector()
        var noise = Noise()
        for i in 0..<600 {
            let t = Double(i) / 60
            var roll = center + noise.next() * noiseDeg
            if outlierEvery > 0, i % outlierEvery == 0 { roll = center + 70 }
            let tracked = !(untrackedEvery > 0 && i % untrackedEvery == 0)
            let result = detector.add(rollDeg: CameraMounting.wrap180(roll), at: t, tracked: tracked)
            if result != .pending { return result }
        }
        return .pending
    }

    func testDetectsQuarterTurnsFromNoisyRoll() {
        XCTAssertEqual(detect(center: -90, noiseDeg: 8), .rotated(270))
        XCTAssertEqual(detect(center: 88, noiseDeg: 10), .rotated(90))
        // Around ±180° the samples wrap; the circular median must not average to 0.
        XCTAssertEqual(detect(center: 180, noiseDeg: 6), .rotated(180))
        // Occasional outliers and untracked frames are tolerated.
        XCTAssertEqual(detect(center: -92, noiseDeg: 5, outlierEvery: 9, untrackedEvery: 7), .rotated(270))
    }

    func testUprightAndHabitualTiltAreNeverStoredAsOffsets() {
        XCTAssertEqual(detect(center: 0, noiseDeg: 6), .upright)
        // A real habitual tilt of 12° is measured, not corrected.
        XCTAssertEqual(detect(center: 12, noiseDeg: 3), .upright)
    }

    func testAmbiguousRollIsUnclear() {
        XCTAssertEqual(detect(center: 45, noiseDeg: 3), .unclear)
        XCTAssertEqual(detect(center: -90, noiseDeg: 60), .unclear)
    }

    func testDetectorNeedsAboutOneSecond() {
        var detector = CameraMountingDetector()
        for i in 0..<59 {
            XCTAssertEqual(detector.add(rollDeg: 90, at: Double(i) / 60, tracked: true), .pending)
        }
        XCTAssertEqual(detector.add(rollDeg: 90, at: 1.0, tracked: true), .rotated(90))
    }

    func testCircularMedianAcrossTheWrap() {
        let m = CameraMountingDetector.circularMedian([179, -179, 178, -178, 180])!
        XCTAssertEqual(abs(m), 180, accuracy: 1.01)
    }

    // MARK: - Roll smoothing

    func testRollSmootherRejectsSingleFrameSpikes() {
        var smoother = RollSmoother()
        var maxValue = 0.0
        for i in 0..<120 {
            let t = Double(i) / 60
            let roll = i == 60 ? 30.0 : 2.0
            maxValue = max(maxValue, smoother.add(rollDeg: roll, at: t, tracked: true) ?? 0)
        }
        XCTAssertLessThan(maxValue, 2.5)
        XCTAssertEqual(smoother.value ?? 0, 2, accuracy: 1e-6)
    }

    func testRollSmootherFollowsSustainedChange() {
        var smoother = RollSmoother()
        for i in 0..<60 { smoother.add(rollDeg: 0, at: Double(i) / 60, tracked: true) }
        for i in 60..<120 { smoother.add(rollDeg: 6, at: Double(i) / 60, tracked: true) }
        XCTAssertEqual(smoother.value ?? 0, 6, accuracy: 0.1)
    }

    func testRollSmootherResetsAfterTrackingGap() {
        var smoother = RollSmoother()
        smoother.add(rollDeg: 10, at: 0, tracked: true)
        smoother.add(rollDeg: 0, at: 0.2, tracked: false)
        XCTAssertEqual(smoother.value ?? 0, 10, accuracy: 1e-9)
        smoother.add(rollDeg: -3, at: 1.0, tracked: true)
        XCTAssertEqual(smoother.value ?? 0, -3, accuracy: 1e-9)
    }

    // MARK: - Guard hysteresis

    private func trackedSample(roll: Double, smoothed: Double?) -> EyeSample {
        var s = EyeSample.noFace(timestamp: 0, receivedAt: 0, stimulus: .idle)
        s.faceDetected = true
        s.isTracked = true
        s.distanceCm = 40
        s.headRollDeg = roll
        s.smoothedHeadRollDeg = smoothed
        return s
    }

    func testGuardUsesSmoothedRoll() {
        let limits = DistanceTiltLimits.sensorAccuracy
        XCTAssertEqual(limits.evaluate(trackedSample(roll: 12, smoothed: 2)), .ok)
        XCTAssertEqual(limits.evaluate(trackedSample(roll: 0, smoothed: 6)), .tilted)
    }

    func testGuardRollHysteresis() {
        var evaluator = GuardEvaluator(limits: .sensorAccuracy)   // 5°, clears below 4.25°
        XCTAssertEqual(evaluator.update(trackedSample(roll: 0, smoothed: 4.9)), .ok)
        XCTAssertEqual(evaluator.update(trackedSample(roll: 0, smoothed: 5.2)), .tilted)
        XCTAssertEqual(evaluator.update(trackedSample(roll: 0, smoothed: 4.6)), .tilted)
        XCTAssertEqual(evaluator.update(trackedSample(roll: 0, smoothed: -4.3)), .tilted)
        XCTAssertEqual(evaluator.update(trackedSample(roll: 0, smoothed: 4.2)), .ok)
        XCTAssertEqual(evaluator.update(trackedSample(roll: 0, smoothed: 4.9)), .ok)
    }

    func testLimitPresets() {
        XCTAssertEqual(DistanceTiltLimits.sensorAccuracy.maxRollDeg, 5)
        XCTAssertEqual(DistanceTiltLimits.smoothPursuit.maxRollDeg, 5)
        XCTAssertEqual(DistanceTiltLimits.npc.maxRollDeg, 5)
        XCTAssertEqual(AlignmentBlock.far.limits.maxRollDeg, 4)
        XCTAssertEqual(AlignmentBlock.near.limits.minCm, 23)
        XCTAssertEqual(DistanceTiltLimits.rollHysteresisDeg, 0.75)
        // NPC limits roll only.
        var s = trackedSample(roll: 0, smoothed: 0)
        s.distanceCm = 8
        XCTAssertEqual(DistanceTiltLimits.npc.evaluate(s), .ok)
    }

    // MARK: - Camera position

    func testCameraPositionSourcePriority() {
        let user = DeviceDisplayTable.portraitCameraPosition(portraitWidth: 393, portraitHeight: 852,
                                                             userPosition: Point2(x: 10, y: 20))
        XCTAssertEqual(user.source, .user)
        XCTAssertEqual(user.position, Point2(x: 10, y: 20))

        let table = DeviceDisplayTable.portraitCameraPosition(portraitWidth: 393, portraitHeight: 852, userPosition: nil)
        XCTAssertEqual(table.source, .table)
        XCTAssertEqual(table.position, Point2(x: 393 / 2 + 44, y: 29))

        let unknown = DeviceDisplayTable.portraitCameraPosition(portraitWidth: 700, portraitHeight: 760, userPosition: nil)
        XCTAssertEqual(unknown.source, .fallback)
        XCTAssertEqual(unknown.position, Point2(x: 350, y: 0))
    }

    func testUnrotateInvertsRotate() {
        let p = Point2(x: 37, y: 112)
        for o in ScreenOrientation.allCases {
            let rotated = DeviceDisplayTable.rotate(p, to: o, portraitWidth: 400, portraitHeight: 800)
            let back = DeviceDisplayTable.unrotate(rotated, from: o, portraitWidth: 400, portraitHeight: 800)
            XCTAssertEqual(back, p, "\(o)")
        }
    }

    func testScreenSetupStatus() {
        var g = geometry(mounting: nil)
        XCTAssertTrue(ScreenSetupStatus(g).needsAttention)
        g.cameraMountingRotationDeg = 0
        XCTAssertFalse(ScreenSetupStatus(g).needsAttention)
        g.cameraPositionSource = .fallback
        XCTAssertTrue(ScreenSetupStatus(g).cameraFallback)
    }

    // MARK: - Scale calibration

    func testNarrowScreenDefaultsToHeightAndHidesLongSide() {
        // Narrow outer display: 54 mm at ~6.5 pt/mm is 351 pt > 300 pt.
        XCTAssertEqual(ScaleCalibrationMath.defaultAxis(portraitWidthPt: 300, estimatedPointsPerMM: 6.5), .height)
        XCTAssertEqual(ScaleCalibrationMath.defaultAxis(portraitWidthPt: 393, estimatedPointsPerMM: 6.0), .width)

        let widthRefs = ScaleCalibrationMath.availableReferences(axisLengthPt: 300, estimatedPointsPerMM: 6.5)
        XCTAssertFalse(widthRefs.contains(.cardLongSide))
        XCTAssertTrue(widthRefs.contains(.ruler))
        let heightRefs = ScaleCalibrationMath.availableReferences(axisLengthPt: 820, estimatedPointsPerMM: 6.5)
        XCTAssertTrue(heightRefs.contains(.cardLongSide))
    }

    func testSliderRangeIsFortyPercentAroundEstimateAndEdgeToEdge() {
        let range = ScaleCalibrationMath.lengthRange(referenceMM: 53.98, estimatedPointsPerMM: 6, axisLengthPt: 900)
        XCTAssertEqual(range.lowerBound, 53.98 * 6 * 0.6, accuracy: 1e-9)
        XCTAssertEqual(range.upperBound, 53.98 * 6 * 1.4, accuracy: 1e-9)

        // Limited by the axis, with no margins.
        let clamped = ScaleCalibrationMath.lengthRange(referenceMM: 53.98, estimatedPointsPerMM: 6.5, axisLengthPt: 300)
        XCTAssertEqual(clamped.upperBound, 300, accuracy: 1e-9)

        XCTAssertEqual(ScaleCalibrationMath.pointsPerMM(lengthPt: 324, referenceMM: 54) ?? 0, 6, accuracy: 1e-12)
        XCTAssertEqual(ScaleCalibrationMath.referenceMM(.cardLongSide, rulerMM: 30), 85.60)
        XCTAssertEqual(ScaleCalibrationMath.referenceMM(.ruler, rulerMM: 40), 40)
    }
}
