// EyeSampleBuilder.swift
// Visual Snow Solace
//
// Turns a RawFaceFrame (values copied out of ARKit) into an EyeSample.
// Pure function of its inputs so it can be tested with synthetic poses.

import Foundation
import simd

nonisolated enum EyeSampleBuilder {

    /// Blend-shape value above which an eye counts as closed.
    static let blinkThreshold = 0.5

    static func build(raw: RawFaceFrame,
                      geometry: ScreenGeometry,
                      stimulus: StimulusState,
                      correction: AffineCorrection?,
                      flipHorizontal: Bool) -> EyeSample {
        guard let face = raw.face,
              let viewMatrix = raw.cameraFromWorld[geometry.orientation] else {
            return .noFace(timestamp: raw.timestamp, receivedAt: raw.receivedAt, stimulus: stimulus)
        }

        let projector = GazeProjector(geometry: geometry, flipHorizontal: flipHorizontal)
        // Correct for a camera that is physically rotated relative to this
        // display's "up" (CameraMounting). Applied to the view matrix so head
        // pose, eye rays, eye midpoint, gaze projection and vergence all use
        // the same display-aligned camera axes.
        let cameraFromWorld = CameraMounting.correctedCameraFromWorld(EyeLabMath.toDouble(viewMatrix),
                                                                      mountingDeg: geometry.appliedMountingRotationDeg)
        let faceFromLeft = EyeLabMath.toDouble(face.faceFromLeftEye)
        let faceFromRight = EyeLabMath.toDouble(face.faceFromRightEye)

        let cameraFromFace = cameraFromWorld * EyeLabMath.toDouble(face.worldFromFace)
        let cameraFromLeft = cameraFromFace * faceFromLeft
        let cameraFromRight = cameraFromFace * faceFromRight

        // Head pose relative to the camera. A face looking squarely into the
        // camera has the identity rotation in camera axes.
        let head = EyeLabMath.eulerYXZ(EyeLabMath.rotation(cameraFromFace))
        let headPosition = projector.cameraToScreenAxes * EyeLabMath.translation(cameraFromFace)

        // Eye rotation relative to the head.
        let leftAngles = EyeLabMath.eyeAngles(forwardInFace: EyeLabMath.zAxis(faceFromLeft))
        let rightAngles = EyeLabMath.eyeAngles(forwardInFace: EyeLabMath.zAxis(faceFromRight))

        // Gaze rays in camera space.
        let leftOrigin = EyeLabMath.translation(cameraFromLeft)
        let rightOrigin = EyeLabMath.translation(cameraFromRight)
        let leftDir = EyeLabMath.zAxis(cameraFromLeft)
        let rightDir = EyeLabMath.zAxis(cameraFromRight)
        let midpoint = (leftOrigin + rightOrigin) / 2

        let gazeLeft = projector.gazePoint(originInCamera: leftOrigin, directionInCamera: leftDir)
        let gazeRight = projector.gazePoint(originInCamera: rightOrigin, directionInCamera: rightDir)
        let gazeCombined = combine(gazeLeft, gazeRight)

        let vergence = EyeLabMath.signedVergenceDeg(leftOrigin: leftOrigin, leftDirection: leftDir,
                                                    rightOrigin: rightOrigin, rightDirection: rightDir)

        let blinkL = Double(face.blinkLeft)
        let blinkR = Double(face.blinkRight)

        return EyeSample(
            frameTimestamp: raw.timestamp,
            receivedAt: raw.receivedAt,
            faceDetected: true,
            isTracked: face.isTracked,
            headPosition: Vec3(headPosition),
            headYawDeg: head.yaw,
            headPitchDeg: head.pitch,
            headRollDeg: head.roll,
            leftEyeYawDeg: leftAngles.yaw,
            leftEyePitchDeg: leftAngles.pitch,
            rightEyeYawDeg: rightAngles.yaw,
            rightEyePitchDeg: rightAngles.pitch,
            lookAtPoint: Vec3(face.lookAtPoint),
            eyeMidpoint: Vec3(projector.screenPoint(fromCamera: midpoint)),
            distanceCm: simd_length(midpoint) * 100,
            gazeLeft: gazeLeft,
            gazeRight: gazeRight,
            gazeCombined: gazeCombined,
            gazeCorrected: gazeCombined.flatMap { p in correction.map { $0.apply(p) } },
            vergenceDeg: vergence.isFinite ? vergence : nil,
            blinkLeft: blinkL,
            blinkRight: blinkR,
            isBlinking: blinkL > blinkThreshold || blinkR > blinkThreshold,
            stimulus: stimulus)
    }

    /// Mean of both eyes' hit points, or whichever one exists.
    static func combine(_ a: Point2?, _ b: Point2?) -> Point2? {
        switch (a, b) {
        case let (a?, b?): return Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }
}
