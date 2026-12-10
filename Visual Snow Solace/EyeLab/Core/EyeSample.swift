// EyeSample.swift
// Visual Snow Solace
//
// Plain data types shared by the Eye Lab: one EyeSample per ARKit frame,
// the stimulus state that was on screen when it was taken, and the raw
// (ARKit-free) frame data the sample is built from. Everything here is
// SwiftUI-free and nonisolated so it can be unit tested and encoded off
// the main actor.

import CoreGraphics
import Foundation
import simd

// MARK: - Small Codable vectors

/// 3-component vector that round-trips through JSON and CSV.
nonisolated struct Vec3: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
    var z: Double

    static let zero = Vec3(x: 0, y: 0, z: 0)

    init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    init(_ v: SIMD3<Double>) {
        self.init(x: v.x, y: v.y, z: v.z)
    }

    init(_ v: SIMD3<Float>) {
        self.init(x: Double(v.x), y: Double(v.y), z: Double(v.z))
    }

    var simd: SIMD3<Double> { SIMD3(x, y, z) }
}

/// 2-D point in window points (UIKit convention: origin top-left, y down).
nonisolated struct Point2: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    init(_ p: CGPoint) {
        self.init(x: Double(p.x), y: Double(p.y))
    }

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }

    static func mean(_ points: [Point2]) -> Point2? {
        guard !points.isEmpty else { return nil }
        let n = Double(points.count)
        return Point2(x: points.reduce(0) { $0 + $1.x } / n,
                      y: points.reduce(0) { $0 + $1.y } / n)
    }
}

// MARK: - Stimulus

nonisolated enum StimulusPhase: String, Codable, Sendable {
    /// Nothing the user should look at (instructions, between tests).
    case idle
    /// Target is visible but the eyes may still be moving to it; not analysed.
    case settle
    /// Target is visible and samples count toward accuracy / precision.
    case record
    /// Long central fixation segment (stability and vergence noise).
    case fixation
    /// Trial thrown away because the distance/tilt guard was violated; kept
    /// in the raw data so the stream stays continuous, never analysed.
    case discarded
}

/// What was on screen when a sample was taken, so every sample pairs
/// "where the target was" with "where the eyes were".
nonisolated struct StimulusState: Codable, Equatable, Sendable {
    var targetId: String?
    /// Target centre in window points.
    var target: Point2?
    var trialIndex: Int?
    var repetition: Int?
    var phase: StimulusPhase

    static let idle = StimulusState(targetId: nil, target: nil, trialIndex: nil, repetition: nil, phase: .idle)
}

// MARK: - Eye Sample

/// One processed face-tracking frame.
///
/// Coordinate conventions (see GazeProjector for details):
/// - "Screen frame": origin at the centre of the display, x to the user's
///   right, y up, z out of the display toward the user, metres.
/// - Gaze points are in window points (origin top-left, y down).
nonisolated struct EyeSample: Codable, Equatable, Sendable {
    /// ARFrame.timestamp (seconds, device uptime clock).
    var frameTimestamp: Double
    /// CACurrentMediaTime() when the frame reached the app.
    var receivedAt: Double

    var faceDetected: Bool
    var isTracked: Bool

    /// Face anchor origin relative to the camera, screen-frame axes, metres.
    var headPosition: Vec3
    /// Head rotation relative to "facing the camera squarely", degrees
    /// (R = Ry(yaw) · Rx(pitch) · Rz(roll) in ARKit camera axes).
    var headYawDeg: Double
    var headPitchDeg: Double
    var headRollDeg: Double
    /// Head roll smoothed for guards and readouts (median over ~250 ms of
    /// tracked samples, then an EMA; see RollSmoother). Set by the tracking
    /// session; nil in samples built outside it and in older runs.
    /// `headRollDeg` stays the raw per-frame value.
    var smoothedHeadRollDeg: Double? = nil

    /// Eye rotation relative to the head. Positive yaw = toward the
    /// subject's right, positive pitch = up.
    var leftEyeYawDeg: Double
    var leftEyePitchDeg: Double
    var rightEyeYawDeg: Double
    var rightEyePitchDeg: Double

    /// ARFaceAnchor.lookAtPoint, face coordinate space, metres.
    var lookAtPoint: Vec3
    /// Midpoint between the eyes in the screen frame, metres.
    var eyeMidpoint: Vec3
    /// Distance from the eye midpoint to the camera, centimetres.
    var distanceCm: Double

    var gazeLeft: Point2?
    var gazeRight: Point2?
    var gazeCombined: Point2?
    /// gazeCombined after the session's affine correction, if one is active.
    var gazeCorrected: Point2?

    /// Angle between the two gaze rays, degrees. Positive = converging.
    var vergenceDeg: Double?

    var blinkLeft: Double
    var blinkRight: Double
    var isBlinking: Bool

    var stimulus: StimulusState

    /// Roll used by distance/tilt guards and readouts: the smoothed value
    /// when available, else the raw one.
    var guardRollDeg: Double { smoothedHeadRollDeg ?? headRollDeg }

    /// True when the sample can be used for gaze statistics.
    var isUsable: Bool {
        faceDetected && isTracked && !isBlinking && gazeCombined != nil
    }

    /// True when the face was not tracked or no gaze point could be computed.
    var isLost: Bool {
        !faceDetected || !isTracked || gazeCombined == nil
    }

    static func noFace(timestamp: Double, receivedAt: Double, stimulus: StimulusState) -> EyeSample {
        EyeSample(frameTimestamp: timestamp, receivedAt: receivedAt,
                  faceDetected: false, isTracked: false,
                  headPosition: .zero, headYawDeg: 0, headPitchDeg: 0, headRollDeg: 0,
                  leftEyeYawDeg: 0, leftEyePitchDeg: 0, rightEyeYawDeg: 0, rightEyePitchDeg: 0,
                  lookAtPoint: .zero, eyeMidpoint: .zero, distanceCm: 0,
                  gazeLeft: nil, gazeRight: nil, gazeCombined: nil, gazeCorrected: nil,
                  vergenceDeg: nil, blinkLeft: 0, blinkRight: 0, isBlinking: false,
                  stimulus: stimulus)
    }
}

// MARK: - Raw frame (ARKit-free snapshot)

/// Values copied out of an ARFrame inside the delegate callback, so the
/// frame itself is never retained and the math can run without ARKit.
nonisolated struct RawFace: Sendable {
    var worldFromFace: simd_float4x4
    var faceFromLeftEye: simd_float4x4
    var faceFromRightEye: simd_float4x4
    var lookAtPoint: SIMD3<Float>
    var isTracked: Bool
    var blinkLeft: Float
    var blinkRight: Float
}

nonisolated struct RawFaceFrame: Sendable {
    var timestamp: Double
    var receivedAt: Double
    /// ARCamera.viewMatrix(for:) for each interface orientation: maps world
    /// coordinates into camera axes aligned with the on-screen UI.
    var cameraFromWorld: [ScreenOrientation: simd_float4x4]
    var face: RawFace?
}
