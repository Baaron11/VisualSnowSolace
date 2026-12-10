// SensorAccuracyTest.swift
// Visual Snow Solace
//
// Registry entry and protocol runner for the sensor accuracy test: a
// randomised 3×3 grid shown twice (0.5 s settle + 1.5 s record per point)
// followed by a 10 s central fixation. The runner owns timing and pausing;
// SensorAccuracyAnalysis (Core) computes the metrics.

import Foundation
import Observation
import SwiftUI

struct SensorAccuracyTest: EyeLabTest {
    static let testId = "sensorAccuracy"

    var id: String { Self.testId }
    var title: String { NSLocalizedString("eyeLab.test.sensorAccuracy.title", comment: "Sensor accuracy test title") }
    var description: String { NSLocalizedString("eyeLab.test.sensorAccuracy.description", comment: "Sensor accuracy test description") }
    var systemImage: String { "scope" }
    var requiredSetup: EyeLabSetupRequirements { [.faceTracking, .physicalScale] }
    var targetDistanceCm: Double? { 40 }
    var guardLimits: DistanceTiltLimits? { .sensorAccuracy }

    func makeView(context: EyeLabTestContext) -> AnyView {
        AnyView(SensorAccuracyTestView(context: context, limits: guardLimits ?? .sensorAccuracy))
    }
}

// MARK: - Runner

@Observable
final class SensorAccuracyRunner {

    enum Stage: Equatable {
        case intro
        case positioning
        case running
        case analyzing
        case results
        case failed(String)
    }

    /// How often a trial is repeated after a guard violation before it is dropped.
    static let maxRetries = 2

    private(set) var stage: Stage = .intro
    private(set) var currentStimulus = StimulusState.idle
    private(set) var progress: Double = 0
    private(set) var isWaitingForPosition = false
    private(set) var report: SensorAccuracyReport?
    private(set) var savedRun: EyeLabRun?
    private(set) var saveError: String?

    /// Set by the view's distanceTiltGuard (debounced).
    var guardViolated = false {
        didSet { if guardViolated { violationInTrial = true } }
    }

    let session: FaceTrackingSession
    let recorder: EyeLabRecorder
    let limits: DistanceTiltLimits

    @ObservationIgnored private var violationInTrial = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(session: FaceTrackingSession, recorder: EyeLabRecorder, limits: DistanceTiltLimits) {
        self.session = session
        self.recorder = recorder
        self.limits = limits
    }

    func showPositioning() {
        stage = .positioning
    }

    func backToIntro() {
        stage = .intro
    }

    /// Starts the protocol. Grid points and centre are window points.
    func start(gridPoints: [Point2], center: Point2) {
        guard gridPoints.count == SensorAccuracyLayout.gridSize * SensorAccuracyLayout.gridSize else { return }
        report = nil
        savedRun = nil
        saveError = nil
        progress = 0
        guardViolated = false
        stage = .running
        task = Task { [weak self] in
            await self?.run(points: gridPoints, center: center)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if session.isRecording { session.endRecording() }
        show(.idle)
        isWaitingForPosition = false
        if stage == .running { stage = .intro }
    }

    // MARK: Protocol

    private func run(points: [Point2], center: Point2) async {
        guard let startGeometry = session.geometry else {
            stage = .failed(NSLocalizedString("eyeLab.sensor.error.noTracking", comment: "No tracking data at start"))
            return
        }
        let startKey = startGeometry.screenKey
        let appliedCorrection = session.correction

        var rng = SystemRandomNumberGenerator()
        let order = SensorAccuracyLayout.trialOrder(using: &rng)
        let totalTrials = Double(order.count + 1)

        session.resetStatistics()
        session.beginRecording()

        for (trial, item) in order.enumerated() {
            let stimulus = StimulusState(targetId: SensorAccuracyLayout.pointId(item.pointIndex),
                                         target: points[item.pointIndex],
                                         trialIndex: trial, repetition: item.repetition, phase: .settle)
            guard await runTrial(stimulus, recordPhase: .record,
                                 recordSeconds: SensorAccuracyLayout.recordSeconds, screenKey: startKey) else { return }
            progress = Double(trial + 1) / totalTrials
        }

        let fixation = StimulusState(targetId: SensorAccuracyLayout.fixationTargetId, target: center,
                                     trialIndex: order.count, repetition: nil, phase: .settle)
        guard await runTrial(fixation, recordPhase: .fixation,
                             recordSeconds: SensorAccuracyLayout.fixationSeconds, screenKey: startKey) else { return }
        progress = 1

        show(.idle)
        let samples = session.endRecording()
        stage = .analyzing
        await Task.yield()

        let geometry = session.geometry ?? startGeometry
        let report = SensorAccuracyAnalysis.analyze(samples: samples, geometry: geometry,
                                                    nominalHz: session.nominalFrameRate)
        if let correction = report.correction {
            session.correction = correction
        }

        var run = EyeLabRun(id: UUID(), testId: SensorAccuracyTest.testId, date: Date(),
                            deviceModel: ScreenGeometryReader.modelIdentifier,
                            systemVersion: ScreenGeometryReader.systemVersion,
                            foldStateGuess: geometry.foldStateGuess,
                            geometry: geometry, nominalFrameRate: session.nominalFrameRate,
                            appliedCorrection: appliedCorrection, learnedCorrection: report.correction,
                            metrics: report.metrics, verdict: report.verdict.rawValue, samples: samples)
        run.recordScreenSetup(geometry: geometry, setup: session.screenSetup)
        do {
            try recorder.save(run)
        } catch {
            saveError = error.localizedDescription
        }
        self.report = report
        self.savedRun = run
        stage = .results
    }

    /// Runs one trial (settle, then record), repeating it when the guard is
    /// violated. Returns false if the run was cancelled or failed.
    private func runTrial(_ stimulus: StimulusState, recordPhase: StimulusPhase,
                          recordSeconds: Double, screenKey: String) async -> Bool {
        var attempts = 0
        while true {
            guard await waitUntilPositioned() else { return false }
            if let key = session.geometry?.screenKey, key != screenKey {
                fail(NSLocalizedString("eyeLab.sensor.error.screenChanged", comment: "Screen size changed during the test"))
                return false
            }

            violationInTrial = false
            var s = stimulus
            s.phase = .settle
            show(s)
            let settled = await pause(SensorAccuracyLayout.settleSeconds)
            if settled == .cancelled { return false }

            if settled == .completed {
                s.phase = recordPhase
                show(s)
                let recorded = await pause(recordSeconds)
                if recorded == .cancelled { return false }
                if recorded == .completed && !violationInTrial { return true }
            }

            // Violated: discard and retry, or give up on this trial.
            if let index = stimulus.trialIndex { session.discardTrial(index) }
            show(.idle)
            attempts += 1
            if attempts > Self.maxRetries { return true }
        }
    }

    private enum PauseResult { case completed, violated, cancelled }

    /// Waits `seconds` on a monotonic clock, ending early on guard violation.
    private func pause(_ seconds: Double) async -> PauseResult {
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(Int(seconds * 1000))
        while clock.now < deadline {
            if Task.isCancelled { return .cancelled }
            if violationInTrial { return .violated }
            let remaining = clock.now.duration(to: deadline)
            try? await Task.sleep(for: min(remaining, .milliseconds(20)))
        }
        return Task.isCancelled ? .cancelled : (violationInTrial ? .violated : .completed)
    }

    /// Blocks while the distance / tilt guard is violated.
    private func waitUntilPositioned() async -> Bool {
        isWaitingForPosition = guardViolated
        while guardViolated {
            if Task.isCancelled { isWaitingForPosition = false; return false }
            show(.idle)
            try? await Task.sleep(for: .milliseconds(100))
        }
        isWaitingForPosition = false
        // Short grace period so the eyes can find the next target calmly.
        try? await Task.sleep(for: .milliseconds(150))
        return !Task.isCancelled
    }

    private func show(_ stimulus: StimulusState) {
        currentStimulus = stimulus
        session.stimulus = stimulus
    }

    private func fail(_ message: String) {
        if session.isRecording { session.endRecording() }
        show(.idle)
        stage = .failed(message)
    }
}
