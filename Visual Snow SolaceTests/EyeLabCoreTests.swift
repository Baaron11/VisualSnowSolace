// EyeLabCoreTests.swift
// Visual Snow SolaceTests
//
// Unit tests for the SwiftUI-free Eye Lab core: gaze projection, Euler
// angles, angular error / precision / BCEA, affine correction, frame-rate
// statistics, guard rules and the EyeSample builder — all on synthetic data.

import simd
import XCTest
@testable import Visual_Snow_Solace

final class EyeLabCoreTests: XCTestCase {

    // 400 × 800 pt portrait screen, 6 pt/mm, camera at the top centre.
    private let ppm = 6000.0
    private lazy var geometry = ScreenGeometry(widthPt: 400, heightPt: 800,
                                               pointsPerMeter: ppm, scaleSource: .userCalibrated,
                                               cameraPositionPt: Point2(x: 200, y: 0),
                                               orientation: .portrait)

    /// Converts a screen-frame position to ARKit camera space (inverse of
    /// GazeProjector.screenPoint(fromCamera:) with no flip).
    private func cameraPoint(fromScreen s: SIMD3<Double>) -> SIMD3<Double> {
        let rel = s - geometry.cameraPositionMeters
        return SIMD3(-rel.x, rel.y, -rel.z)
    }

    private func cameraDirection(fromScreen d: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(-d.x, d.y, -d.z)
    }

    // MARK: - Geometry basics

    func testScreenMetersRoundTrip() {
        let p = Point2(x: 260, y: 520)
        let m = geometry.screenMeters(from: p)
        XCTAssertEqual(m.x, 0.01, accuracy: 1e-12)
        XCTAssertEqual(m.y, -0.02, accuracy: 1e-12)
        let back = geometry.windowPoint(fromScreenMeters: SIMD2(m.x, m.y))
        XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
    }

    func testScreenKeyIsOrientationIndependent() {
        XCTAssertEqual(ScreenGeometry.screenKey(width: 393, height: 852), "393x852")
        XCTAssertEqual(ScreenGeometry.screenKey(width: 852, height: 393), "393x852")
    }

    func testPointsPerMeterFromPPI() {
        // 460 ppi at 3× → 153.33 pt/in → 6036.7 pt/m.
        XCTAssertEqual(PhysicalScale.pointsPerMeter(ppi: 460, nativeScale: 3), 460.0 / 3 / 0.0254, accuracy: 1e-9)
    }

    func testPhysicalScalePrefersUserCalibration() {
        let calibrated = PhysicalScale.resolve(modelIdentifier: "iPhone16,1", nativeScale: 3, calibratedPointsPerMM: 6.5)
        XCTAssertEqual(calibrated.source, .userCalibrated)
        XCTAssertEqual(calibrated.pointsPerMeter, 6500, accuracy: 1e-9)

        let table = PhysicalScale.resolve(modelIdentifier: "iPhone16,1", nativeScale: 3, calibratedPointsPerMM: nil)
        XCTAssertEqual(table.source, .modelTable)

        let unknown = PhysicalScale.resolve(modelIdentifier: "iPhone99,9", nativeScale: 3, calibratedPointsPerMM: nil)
        XCTAssertEqual(unknown.source, .estimated)
    }

    func testCameraRotationForLandscape() {
        let portrait = Point2(x: 200, y: 0) // top centre of a 400 × 800 portrait screen
        let right = DeviceDisplayTable.rotate(portrait, to: .landscapeRight, portraitWidth: 400, portraitHeight: 800)
        XCTAssertEqual(right, Point2(x: 0, y: 200), "device top on the left")
        let left = DeviceDisplayTable.rotate(portrait, to: .landscapeLeft, portraitWidth: 400, portraitHeight: 800)
        XCTAssertEqual(left, Point2(x: 800, y: 200), "device top on the right")
        let upsideDown = DeviceDisplayTable.rotate(portrait, to: .portraitUpsideDown, portraitWidth: 400, portraitHeight: 800)
        XCTAssertEqual(upsideDown, Point2(x: 200, y: 800))
    }

    // MARK: - Gaze projection

    func testStraightGazeHitsPointInFrontOfEye() {
        let projector = GazeProjector(geometry: geometry)
        let eye = cameraPoint(fromScreen: SIMD3(0, 0, 0.4))
        let dir = cameraDirection(fromScreen: SIMD3(0, 0, -1))
        let hit = projector.gazePoint(originInCamera: eye, directionInCamera: dir)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.x ?? 0, 200, accuracy: 1e-6)
        XCTAssertEqual(hit?.y ?? 0, 400, accuracy: 1e-6)
    }

    func testOffsetGazeHitsExpectedPoint() {
        let projector = GazeProjector(geometry: geometry)
        let eyeS = SIMD3(0.0, 0.0, 0.4)
        let targetS = SIMD3(0.01, -0.02, 0.0)
        let hit = projector.gazePoint(originInCamera: cameraPoint(fromScreen: eyeS),
                                      directionInCamera: cameraDirection(fromScreen: targetS - eyeS))
        XCTAssertEqual(hit?.x ?? 0, 260, accuracy: 1e-6)
        XCTAssertEqual(hit?.y ?? 0, 520, accuracy: 1e-6)
    }

    func testFlipHorizontalMirrorsX() {
        let flipped = GazeProjector(geometry: geometry, flipHorizontal: true)
        let eyeS = SIMD3(0.0, 0.0, 0.4)
        let hit = flipped.gazePoint(originInCamera: cameraPoint(fromScreen: eyeS),
                                    directionInCamera: cameraDirection(fromScreen: SIMD3(0.01, 0, -0.4)))
        XCTAssertEqual(hit?.x ?? 0, 140, accuracy: 1e-6)
    }

    func testRayPointingAwayFromScreenHasNoHit() {
        XCTAssertNil(GazeProjector.intersectScreenPlane(origin: SIMD3(0, 0, 0.4), direction: SIMD3(0, 0, 1)))
        XCTAssertNil(GazeProjector.intersectScreenPlane(origin: SIMD3(0, 0, 0.4), direction: SIMD3(1, 0, 0)))
    }

    // MARK: - Angles

    func testEulerRoundTrip() {
        let r = EyeLabMath.rotationYXZ(yawDeg: 12, pitchDeg: -7, rollDeg: 4)
        let e = EyeLabMath.eulerYXZ(r)
        XCTAssertEqual(e.yaw, 12, accuracy: 1e-9)
        XCTAssertEqual(e.pitch, -7, accuracy: 1e-9)
        XCTAssertEqual(e.roll, 4, accuracy: 1e-9)
    }

    func testEyeAnglesSigns() {
        let a = EyeLabMath.radians(10)
        // Face +x is the subject's LEFT, so −x is toward the subject's right.
        let right = EyeLabMath.eyeAngles(forwardInFace: SIMD3(-sin(a), 0, cos(a)))
        XCTAssertEqual(right.yaw, 10, accuracy: 1e-9)
        let up = EyeLabMath.eyeAngles(forwardInFace: SIMD3(0, sin(a), cos(a)))
        XCTAssertEqual(up.pitch, 10, accuracy: 1e-9)
    }

    func testSignedVergence() {
        let left = SIMD3(-0.03, 0.0, 0.0)
        let right = SIMD3(0.03, 0.0, 0.0)
        let target = SIMD3(0.0, 0.0, 0.4)
        let converging = EyeLabMath.signedVergenceDeg(leftOrigin: left, leftDirection: target - left,
                                                      rightOrigin: right, rightDirection: target - right)
        XCTAssertEqual(converging, 2 * EyeLabMath.degrees(atan(0.03 / 0.4)), accuracy: 1e-9)

        let diverging = EyeLabMath.signedVergenceDeg(leftOrigin: left, leftDirection: SIMD3(-0.01, 0, 1),
                                                     rightOrigin: right, rightDirection: SIMD3(0.01, 0, 1))
        XCTAssertLessThan(diverging, 0)
    }

    func testAngularSeparationOfOneDegree() {
        let eye = SIMD3(0.0, 0.0, 0.4)
        let dx = 0.4 * tan(EyeLabMath.radians(1)) * ppm
        let deg = EyeLabMetrics.angularSeparationDeg(eye: eye, Point2(x: 200, y: 400),
                                                     Point2(x: 200 + dx, y: 400), geometry: geometry)
        XCTAssertEqual(deg, 1, accuracy: 1e-9)
    }

    // MARK: - Accuracy / precision

    private func sample(gaze: Point2?, target: Point2?, t: Double, targetId: String = "p4",
                        trial: Int? = 0, repetition: Int? = 0,
                        tracked: Bool = true, blinking: Bool = false) -> EyeSample {
        var s = EyeSample.noFace(timestamp: t, receivedAt: t,
                                 stimulus: StimulusState(targetId: targetId, target: target, trialIndex: trial,
                                                         repetition: repetition, phase: .record))
        s.faceDetected = true
        s.isTracked = tracked
        s.isBlinking = blinking
        s.eyeMidpoint = Vec3(x: 0, y: 0, z: 0.4)
        s.distanceCm = 40
        s.gazeLeft = gaze
        s.gazeRight = gaze
        s.gazeCombined = gaze
        return s
    }

    private func pointsForDegrees(_ deg: Double) -> Double {
        0.4 * tan(EyeLabMath.radians(deg)) * ppm
    }

    func testAccuracyOfConstantOffset() {
        let target = Point2(x: 200, y: 400)
        let gaze = Point2(x: 200 + pointsForDegrees(1), y: 400)
        let samples = (0..<30).map { sample(gaze: gaze, target: target, t: Double($0) / 60) }
        let q = EyeLabMetrics.gazeQuality(samples, geometry: geometry) { $0.gazeCombined }
        XCTAssertEqual(q.accuracyDeg ?? 0, 1, accuracy: 1e-6)
        XCTAssertEqual(q.precisionRMSDeg ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(q.sampleCount, 30)
    }

    func testPrecisionOfAlternatingSamples() {
        let target = Point2(x: 200, y: 400)
        let a = Point2(x: 200 - pointsForDegrees(0.25), y: 400)
        let b = Point2(x: 200 + pointsForDegrees(0.25), y: 400)
        let samples = (0..<40).map { sample(gaze: $0.isMultiple(of: 2) ? a : b, target: target, t: Double($0) / 60) }
        let q = EyeLabMetrics.gazeQuality(samples, geometry: geometry) { $0.gazeCombined }
        XCTAssertEqual(q.precisionRMSDeg ?? 0, 0.5, accuracy: 1e-6)
        XCTAssertEqual(q.accuracyDeg ?? 0, 0.25, accuracy: 1e-6)
    }

    func testUntrackedAndBlinkSamplesAreExcluded() {
        let target = Point2(x: 200, y: 400)
        var samples = (0..<10).map { sample(gaze: target, target: target, t: Double($0) / 60) }
        samples.append(sample(gaze: Point2(x: 0, y: 0), target: target, t: 1, tracked: false))
        samples.append(sample(gaze: Point2(x: 0, y: 0), target: target, t: 1.1, blinking: true))
        let q = EyeLabMetrics.gazeQuality(samples, geometry: geometry) { $0.gazeCombined }
        XCTAssertEqual(q.sampleCount, 10)
        XCTAssertEqual(q.accuracyDeg ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(EyeLabMetrics.lostPercent(samples), 100.0 / 12, accuracy: 1e-9)
    }

    func testBCEAOfKnownSpread() {
        let xs = [-1.0, 1, -1, 1]
        let ys = [-1.0, -1, 1, 1]
        let bcea = EyeLabMetrics.bcea(xs: xs, ys: ys)
        // σx = σy = √(4/3), ρ = 0.
        XCTAssertEqual(bcea ?? 0, 2 * 1.14 * Double.pi * (4.0 / 3.0), accuracy: 1e-9)
    }

    func testBCEAOfPerfectlyCorrelatedDataIsZero() {
        let xs = [0.0, 1, 2, 3, 4]
        XCTAssertEqual(EyeLabMetrics.bcea(xs: xs, ys: xs) ?? 1, 0, accuracy: 1e-9)
    }

    // MARK: - Affine correction

    func testAffineFitRecoversKnownTransform() {
        let truth = AffineCorrection(a: 1.05, b: 0.02, c: -12, d: -0.01, e: 0.97, f: 30)
        let measured = SensorAccuracyLayout.gridPoints(x: 0, y: 0, width: 400, height: 800)
        let targets = measured.map(truth.apply)
        let fit = AffineCorrection.fit(measured: measured, target: targets)
        XCTAssertNotNil(fit)
        for (m, t) in zip(measured, targets) {
            let p = fit!.apply(m)
            XCTAssertEqual(p.x, t.x, accuracy: 1e-6)
            XCTAssertEqual(p.y, t.y, accuracy: 1e-6)
        }
    }

    func testAffineFitRejectsCollinearPoints() {
        let line = [Point2(x: 0, y: 0), Point2(x: 1, y: 1), Point2(x: 2, y: 2), Point2(x: 3, y: 3)]
        XCTAssertNil(AffineCorrection.fit(measured: line, target: line))
    }

    func testCrossValidatedCorrectionRemovesSystematicOffset() {
        let targets = SensorAccuracyLayout.gridPoints(x: 0, y: 0, width: 400, height: 800)
        var samples: [EyeSample] = []
        var t = 0.0
        for rep in 0..<2 {
            for (i, target) in targets.enumerated() {
                for _ in 0..<10 {
                    // Systematic error: shifted 30 pt right and scaled 10 %.
                    let gaze = Point2(x: target.x * 1.1 + 30, y: target.y * 1.1 - 20)
                    samples.append(sample(gaze: gaze, target: target, t: t, targetId: SensorAccuracyLayout.pointId(i),
                                          trial: rep * 9 + i, repetition: rep))
                    t += 1.0 / 60
                }
            }
        }
        let report = SensorAccuracyAnalysis.analyze(samples: samples, geometry: geometry, nominalHz: 60)
        XCTAssertGreaterThan(report.combined.accuracyDeg ?? 0, 0.5)
        XCTAssertEqual(report.crossValidatedAccuracyDeg ?? 1, 0, accuracy: 1e-6)
        XCTAssertEqual(report.points.count, 9)
        XCTAssertNotNil(report.correction)
    }

    // MARK: - Layout

    func testGridPointsAndTrialOrder() {
        let points = SensorAccuracyLayout.gridPoints(x: 0, y: 50, width: 400, height: 700)
        XCTAssertEqual(points.count, 9)
        XCTAssertEqual(points[4], Point2(x: 200, y: 400))
        XCTAssertEqual(points[0], Point2(x: 44, y: 120))

        var rng = SystemRandomNumberGenerator()
        let order = SensorAccuracyLayout.trialOrder(using: &rng)
        XCTAssertEqual(order.count, 18)
        for rep in 0..<2 {
            XCTAssertEqual(Set(order.filter { $0.repetition == rep }.map(\.pointIndex)), Set(0..<9))
        }
    }

    // MARK: - Sample rate

    func testDroppedFramesAndEffectiveRate() {
        var timestamps = (0..<61).map { Double($0) / 60 }
        timestamps.remove(at: 30) // one missing frame
        XCTAssertEqual(EyeLabMetrics.droppedFrames(timestamps, nominalRateHz: 60), 1)
        XCTAssertEqual(EyeLabMetrics.effectiveRateHz(timestamps) ?? 0, 59, accuracy: 1e-9)
    }

    // MARK: - Guard

    func testGuardLimits() {
        let limits = DistanceTiltLimits.standard40cm
        var s = sample(gaze: nil, target: nil, t: 0)
        XCTAssertEqual(limits.evaluate(s), .ok)
        s.distanceCm = 30
        XCTAssertEqual(limits.evaluate(s), .tooClose)
        s.distanceCm = 50
        XCTAssertEqual(limits.evaluate(s), .tooFar)
        s.distanceCm = 40
        s.headRollDeg = -4
        XCTAssertEqual(limits.evaluate(s), .ok, "4° is inside the 5° sensor-accuracy limit")
        s.headRollDeg = -6
        XCTAssertEqual(limits.evaluate(s), .tilted)
        s.isTracked = false
        XCTAssertEqual(limits.evaluate(s), .noFace)
        XCTAssertEqual(limits.evaluate(nil), .noFace)
    }

    func testGuardDebouncerNeedsPersistence() {
        var d = GuardDebouncer(violationDelay: 0.3, recoveryDelay: 0.5)
        XCTAssertFalse(d.update(status: .tooFar, at: 0))
        XCTAssertFalse(d.update(status: .ok, at: 0.1))       // glitch ignored
        XCTAssertFalse(d.update(status: .tooFar, at: 0.2))
        XCTAssertTrue(d.update(status: .tooFar, at: 0.55))   // persisted ≥ 0.3 s
        XCTAssertTrue(d.update(status: .ok, at: 0.6))
        XCTAssertFalse(d.update(status: .ok, at: 1.2))       // recovered after ≥ 0.5 s
    }

    // MARK: - Sample builder

    /// Rigid transform whose +z axis points along `forward`.
    private func transform(position: SIMD3<Float>, forward: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(forward)
        let x = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), z))
        let y = simd_cross(z, x)
        return simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(position, 1)))
    }

    func testBuilderWithConvergingEyesHitsTargetAndReportsVergence() {
        // World = camera space (identity view matrix). Face 40 cm in front of
        // the screen centre, facing the camera squarely.
        let facePosCamera = cameraPoint(fromScreen: SIMD3(0, 0, 0.4))
        let face = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0),
                                           SIMD4(Float(facePosCamera.x), Float(facePosCamera.y), Float(facePosCamera.z), 1)))
        // Eyes 3 cm either side, both aimed at the screen centre 40 cm away
        // (face space +z points toward the screen here).
        let leftPos = SIMD3<Float>(0.03, 0, 0)
        let rightPos = SIMD3<Float>(-0.03, 0, 0)
        let target = SIMD3<Float>(0, 0, 0.4)
        let raw = RawFaceFrame(
            timestamp: 1, receivedAt: 1,
            cameraFromWorld: [.portrait: matrix_identity_float4x4],
            face: RawFace(worldFromFace: face,
                          faceFromLeftEye: transform(position: leftPos, forward: target - leftPos),
                          faceFromRightEye: transform(position: rightPos, forward: target - rightPos),
                          lookAtPoint: target, isTracked: true, blinkLeft: 0.1, blinkRight: 0.7))

        let s = EyeSampleBuilder.build(raw: raw, geometry: geometry, stimulus: .idle, correction: nil, flipHorizontal: false)

        XCTAssertTrue(s.faceDetected)
        XCTAssertEqual(s.gazeCombined?.x ?? 0, 200, accuracy: 0.5)
        XCTAssertEqual(s.gazeCombined?.y ?? 0, 400, accuracy: 0.5)
        XCTAssertEqual(s.gazeLeft?.x ?? 0, 200, accuracy: 0.5)
        XCTAssertEqual(s.vergenceDeg ?? 0, 2 * EyeLabMath.degrees(atan(0.03 / 0.4)), accuracy: 0.01)
        XCTAssertEqual(s.distanceCm, simd_length(facePosCamera) * 100, accuracy: 0.01)
        XCTAssertEqual(s.headRollDeg, 0, accuracy: 1e-4)
        XCTAssertEqual(s.eyeMidpoint.z, 0.4, accuracy: 1e-5)
        XCTAssertTrue(s.isBlinking, "right eye blink 0.7 > 0.5")
        XCTAssertNil(s.gazeCorrected)
    }

    func testBuilderWithoutFaceProducesLostSample() {
        let raw = RawFaceFrame(timestamp: 2, receivedAt: 2, cameraFromWorld: [:], face: nil)
        let s = EyeSampleBuilder.build(raw: raw, geometry: geometry, stimulus: .idle, correction: nil, flipHorizontal: false)
        XCTAssertFalse(s.faceDetected)
        XCTAssertTrue(s.isLost)
    }

    // MARK: - CSV

    func testCSVRowMatchesHeader() {
        let s = sample(gaze: Point2(x: 1.5, y: 2.5), target: Point2(x: 3, y: 4), t: 0.5)
        XCTAssertEqual(EyeSampleCSV.row(s).count, EyeSampleCSV.header.count)
        let doc = EyeSampleCSV.document([s, s])
        XCTAssertEqual(doc.split(separator: "\n").count, 3)
        XCTAssertEqual(EyeSampleCSV.escape("a,b"), "\"a,b\"")
    }
}
