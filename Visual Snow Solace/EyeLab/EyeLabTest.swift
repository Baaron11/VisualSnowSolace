// EyeLabTest.swift
// Visual Snow Solace
//
// Plug-in point for Eye Lab tests. A test describes its setup needs and
// builds its own view; the Eye Lab menu lists everything in the registry.
// To add a test: make a type conforming to EyeLabTest and append it to
// EyeLabTestRegistry.tests.

import SwiftUI

/// Setup a test needs before it can run.
nonisolated struct EyeLabSetupRequirements: OptionSet, Hashable, Sendable {
    let rawValue: Int

    /// ARKit face tracking (TrueDepth / A12+ front camera).
    static let faceTracking = EyeLabSetupRequirements(rawValue: 1 << 0)
    /// Red/green (or custom) anaglyph glasses; use `context.anaglyphPalette`.
    static let anaglyph = EyeLabSetupRequirements(rawValue: 1 << 1)
    /// Accurate points-per-millimetre (credit-card calibration recommended
    /// when the device is not in the built-in table).
    static let physicalScale = EyeLabSetupRequirements(rawValue: 1 << 2)
    /// A prior sensor accuracy run in this app session (affine correction).
    static let gazeCorrection = EyeLabSetupRequirements(rawValue: 1 << 3)
}

/// Shared services handed to every test view.
struct EyeLabTestContext {
    let session: FaceTrackingSession
    let recorder: EyeLabRecorder
    /// Current glasses colours (balance and lens swap applied), for anaglyph tests.
    let anaglyphPalette: AnaglyphPalette
}

protocol EyeLabTest {
    /// Stable identifier, stored with every run.
    var id: String { get }
    var title: String { get }
    var description: String { get }
    var systemImage: String { get }
    var requiredSetup: EyeLabSetupRequirements { get }
    /// Intended viewing distance in centimetres, if the test has one.
    var targetDistanceCm: Double? { get }
    /// Distance / tilt limits the test enforces with `.distanceTiltGuard`.
    var guardLimits: DistanceTiltLimits? { get }

    func makeView(context: EyeLabTestContext) -> AnyView
}

extension EyeLabTest {
    var guardLimits: DistanceTiltLimits? {
        guard let cm = targetDistanceCm else { return nil }
        return DistanceTiltLimits(minCm: cm - 5, maxCm: cm + 5, maxRollDeg: 3)
    }
}

enum EyeLabTestRegistry {
    /// Every test shown in the Eye Lab menu, in display order.
    static let tests: [any EyeLabTest] = [
        SensorAccuracyTest(),
        DissociatedAlignmentTest(),
        NPCTest(),
        SmoothPursuitTest(),
    ]

    static func test(id: String) -> (any EyeLabTest)? {
        tests.first { $0.id == id }
    }
}
