// SmoothPursuitTestView.swift
// Visual Snow Solace
//
// Experimental smooth pursuit test. A dot moves horizontally, vertically,
// diagonally and in a figure-8 at configurable angular speeds (default
// 10°/s and 20°/s), 2 cycles each. Target positions are computed every
// display frame from the live viewing distance (x = d·tan θ), so the
// angular speed stays constant if the user drifts.
//
// Results (SmoothPursuitAnalysis): pursuit gain per eye over steady-state
// samples, catch-up saccade CANDIDATES above a configurable speed
// threshold, left/right symmetry indices and a Swift Charts plot of target
// vs eye position for one segment. At ~60 Hz with ARKit smoothing these
// are approximate and labelled as such.
//
// Reduce Motion (app setting or system) shows a warning before the moving
// dot starts.

import Charts
import Observation
import QuartzCore
import SwiftUI
import UIKit

struct SmoothPursuitTest: EyeLabTest {
    static let testId = "smoothPursuit"

    var id: String { Self.testId }
    var title: String { NSLocalizedString("eyeLab.test.pursuit.title", comment: "Smooth pursuit test title") }
    var description: String { NSLocalizedString("eyeLab.test.pursuit.description", comment: "Smooth pursuit test description") }
    var systemImage: String { "point.topleft.down.to.point.bottomright.curvepath" }
    var requiredSetup: EyeLabSetupRequirements { [.faceTracking, .physicalScale] }
    var targetDistanceCm: Double? { 40 }
    var guardLimits: DistanceTiltLimits? { .smoothPursuit }

    func makeView(context: EyeLabTestContext) -> AnyView {
        AnyView(SmoothPursuitTestView(context: context, limits: guardLimits ?? .smoothPursuit))
    }
}

enum SmoothPursuitSettingsKey {
    static let slowSpeed = "eyeLab.pursuit.slowSpeed"
    static let fastSpeed = "eyeLab.pursuit.fastSpeed"
    static let saccadeThreshold = "eyeLab.pursuit.saccadeThreshold"
}

// MARK: - Display link

/// Calls `handler` once per display refresh on the main run loop.
final class EyeLabDisplayLink: NSObject {
    private var link: CADisplayLink?
    private var handler: (() -> Void)?

    func start(_ handler: @escaping () -> Void) {
        stop()
        self.handler = handler
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        handler = nil
    }

    @objc private func tick() {
        handler?()
    }
}

// MARK: - Segments and report

struct PursuitSegmentSpec: Identifiable {
    let trialIndex: Int
    let trajectory: PursuitTrajectory
    /// CACurrentMediaTime() when the target started moving.
    var startTime: Double = 0

    var id: Int { trialIndex }
    var path: EyeLabPursuitPath { trajectory.path }
    var speed: Double { trajectory.speedDegPerSec }

    var key: String { "\(path.rawValue).\(Int(speed.rounded()))" }
}

struct PursuitSegmentOutcome: Identifiable {
    let spec: PursuitSegmentSpec
    let result: PursuitSegmentResult
    var id: Int { spec.trialIndex }
}

struct PursuitPlotPoint: Identifiable {
    let id = UUID()
    let t: Double
    let value: Double
    let series: String
}

struct SmoothPursuitReport {
    var outcomes: [PursuitSegmentOutcome]
    var plot: [PursuitPlotPoint]
    var plotTitle: String
    var slowSpeed: Double
    var fastSpeed: Double
    var saccadeThreshold: Double

    private func mean(_ values: [Double?]) -> Double? { EyeLabMath.mean(values.compactMap { $0 }) }

    var gainLeft: Double? { mean(outcomes.map(\.result.left.gain)) }
    var gainRight: Double? { mean(outcomes.map(\.result.right.gain)) }
    var saccadesLeft: Int { outcomes.reduce(0) { $0 + $1.result.left.saccadeCandidates } }
    var saccadesRight: Int { outcomes.reduce(0) { $0 + $1.result.right.saccadeCandidates } }

    /// Left eye vs right eye.
    var gainSymmetry: Double? { SmoothPursuitAnalysis.symmetryIndex(gainLeft, gainRight) }
    var saccadeSymmetry: Double? { SmoothPursuitAnalysis.symmetryIndex(Double(saccadesLeft), Double(saccadesRight)) }

    /// Target moving left vs right (horizontal component, both eyes).
    var gainLeftward: Double? {
        mean(outcomes.filter { $0.spec.path.hasHorizontalComponent }
                .flatMap { [$0.result.left.gainLeftward, $0.result.right.gainLeftward] })
    }
    var gainRightward: Double? {
        mean(outcomes.filter { $0.spec.path.hasHorizontalComponent }
                .flatMap { [$0.result.left.gainRightward, $0.result.right.gainRightward] })
    }
    var directionSymmetry: Double? { SmoothPursuitAnalysis.symmetryIndex(gainLeftward, gainRightward) }

    func gain(atSpeed speed: Double) -> Double? {
        mean(outcomes.filter { abs($0.spec.speed - speed) < 0.01 }
                .flatMap { [$0.result.left.gain, $0.result.right.gain] })
    }

    var metrics: [EyeLabMetric] {
        var m: [EyeLabMetric] = []
        func add(_ key: String, _ value: Double?, _ unit: String, headline: Bool = false) {
            if let value, value.isFinite { m.append(EyeLabMetric(key: key, value: value, unit: unit, isHeadline: headline)) }
        }
        add("pursuit.gain.left", gainLeft, "", headline: true)
        add("pursuit.gain.right", gainRight, "", headline: true)
        add("pursuit.saccades.left", Double(saccadesLeft), "")
        add("pursuit.saccades.right", Double(saccadesRight), "")
        add("pursuit.si.gain", gainSymmetry, "%")
        add("pursuit.si.saccades", saccadeSymmetry, "%")
        add("pursuit.gain.leftward", gainLeftward, "")
        add("pursuit.gain.rightward", gainRightward, "")
        add("pursuit.si.direction", directionSymmetry, "%")
        add("pursuit.gain.slow", gain(atSpeed: slowSpeed), "")
        add("pursuit.gain.fast", gain(atSpeed: fastSpeed), "")
        add("pursuit.speed.slow", slowSpeed, "°/s")
        add("pursuit.speed.fast", fastSpeed, "°/s")
        add("pursuit.saccadeThreshold", saccadeThreshold, "°/s")
        for o in outcomes {
            let k = "pursuit.seg.\(o.spec.key)"
            add("\(k).gainL", o.result.left.gain, "")
            add("\(k).gainR", o.result.right.gain, "")
            add("\(k).sacL", Double(o.result.left.saccadeCandidates), "")
            add("\(k).sacR", Double(o.result.right.saccadeCandidates), "")
            add("\(k).amplitude", o.spec.trajectory.amplitudeDeg, "°")
        }
        return m
    }
}

// MARK: - Runner

@Observable
final class SmoothPursuitRunner {

    enum Stage: Equatable {
        case intro
        case positioning
        case running
        case analyzing
        case results
        case failed(String)
    }

    static let maxRetries = 2
    static let fixationSeconds = 1.0
    static let cycles = 2

    private(set) var stage: Stage = .intro
    private(set) var currentTarget: Point2?
    private(set) var progress: Double = 0
    private(set) var report: SmoothPursuitReport?
    private(set) var savedRun: EyeLabRun?
    private(set) var saveError: String?
    private(set) var currentLabel = ""

    var guardViolated = false {
        didSet { if guardViolated { violationInSegment = true } }
    }

    let session: FaceTrackingSession
    let recorder: EyeLabRecorder
    let limits: DistanceTiltLimits

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let displayLink = EyeLabDisplayLink()
    @ObservationIgnored private var violationInSegment = false
    @ObservationIgnored private var smoothedDistanceM: Double = 0.4
    @ObservationIgnored private var activeTrajectory: PursuitTrajectory?
    @ObservationIgnored private var activeStart: Double = 0
    @ObservationIgnored private var activeTrial = 0
    @ObservationIgnored private var activeTargetId = ""
    @ObservationIgnored private var activeGeometry: ScreenGeometry?
    @ObservationIgnored private var halfExtentPt = (width: 150.0, height: 300.0)

    init(session: FaceTrackingSession, recorder: EyeLabRecorder, limits: DistanceTiltLimits) {
        self.session = session
        self.recorder = recorder
        self.limits = limits
    }

    func showIntro() { stage = .intro }
    func showPositioning() { stage = .positioning }

    func start(slowSpeed: Double, fastSpeed: Double, saccadeThreshold: Double) {
        report = nil
        savedRun = nil
        saveError = nil
        progress = 0
        guardViolated = false
        stage = .running
        task = Task { [weak self] in
            await self?.run(speeds: [slowSpeed, fastSpeed], saccadeThreshold: saccadeThreshold)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        displayLink.stop()
        if session.isRecording { session.endRecording() }
        show(nil, phase: .idle)
        if stage == .running { stage = .intro }
    }

    // MARK: Protocol

    private func run(speeds: [Double], saccadeThreshold: Double) async {
        guard let geometry = session.geometry else {
            fail(NSLocalizedString("eyeLab.sensor.error.noTracking", comment: "No tracking data at start"))
            return
        }
        activeGeometry = geometry
        let insets = ScreenGeometryReader.safeAreaInsets
        halfExtentPt = (width: geometry.widthPt / 2 - Double(max(insets.left, insets.right)) - 12,
                        height: geometry.heightPt / 2 - Double(max(insets.top, insets.bottom)) - 12)

        var plan: [(EyeLabPursuitPath, Double)] = []
        for speed in speeds {
            for path in EyeLabPursuitPath.allCases { plan.append((path, speed)) }
        }

        session.resetStatistics()
        session.beginRecording()
        var specs: [PursuitSegmentSpec] = []

        for (index, item) in plan.enumerated() {
            guard let spec = await runSegment(path: item.0, speed: item.1, trialIndex: index,
                                              screenKey: geometry.screenKey) else {
                if stage == .running { cancel() }
                return
            }
            if spec.startTime > 0 { specs.append(spec) }
            progress = Double(index + 1) / Double(plan.count)
        }

        show(nil, phase: .idle)
        let samples = session.endRecording()
        stage = .analyzing
        await Task.yield()

        let report = Self.analyze(specs: specs, samples: samples, geometry: geometry,
                                  slow: speeds[0], fast: speeds[1], threshold: saccadeThreshold)
        if let run = EyeLabRunFactory.make(testId: SmoothPursuitTest.testId, session: session, geometry: geometry,
                                           metrics: report.metrics, samples: samples) {
            let result = EyeLabRunFactory.save(run, recorder: recorder)
            savedRun = result.run
            saveError = result.error
        }
        self.report = report
        stage = .results
    }

    /// Runs one segment (fixation, then motion), repeating it after a guard
    /// violation. Returns nil when cancelled; a spec with startTime 0 when the
    /// segment was skipped after too many retries.
    private func runSegment(path: EyeLabPursuitPath, speed: Double, trialIndex: Int,
                            screenKey: String) async -> PursuitSegmentSpec? {
        var attempts = 0
        currentLabel = String(format: NSLocalizedString("eyeLab.pursuit.running.label", comment: "%1$@ path at %2$.0f°/s"),
                              EyeLabText.pursuitPath(path), speed)
        while true {
            guard await waitUntilPositioned() else { return nil }
            if let key = session.geometry?.screenKey, key != screenKey {
                fail(NSLocalizedString("eyeLab.sensor.error.screenChanged", comment: "Screen size changed during the test"))
                return nil
            }
            violationInSegment = false
            activeTrial = trialIndex
            activeTargetId = "pursuit.\(path.rawValue).\(Int(speed.rounded()))"

            // Central fixation so the eyes start on the target.
            show(activeGeometry?.center, phase: .fixation)
            let fixation = await pause(Self.fixationSeconds)
            if fixation == .cancelled { return nil }

            if fixation == .completed {
                updateDistance()
                let ppm = activeGeometry?.pointsPerMeter ?? 6000
                let amplitude = PursuitTrajectory.fittingAmplitude(
                    path: path, halfWidthM: halfExtentPt.width / ppm, halfHeightM: halfExtentPt.height / ppm,
                    distanceM: smoothedDistanceM)
                let trajectory = PursuitTrajectory(path: path, speedDegPerSec: speed,
                                                   amplitudeDeg: amplitude, cycles: Self.cycles)
                activeTrajectory = trajectory
                activeStart = CACurrentMediaTime()
                displayLink.start { [weak self] in self?.tick() }
                let moved = await pause(trajectory.duration)
                displayLink.stop()
                activeTrajectory = nil
                if moved == .cancelled { return nil }
                if moved == .completed && !violationInSegment {
                    show(activeGeometry?.center, phase: .settle)
                    return PursuitSegmentSpec(trialIndex: trialIndex, trajectory: trajectory, startTime: activeStart)
                }
            }

            session.discardTrial(trialIndex)
            show(nil, phase: .idle)
            attempts += 1
            if attempts > Self.maxRetries {
                return PursuitSegmentSpec(trialIndex: trialIndex,
                                          trajectory: PursuitTrajectory(path: path, speedDegPerSec: speed, amplitudeDeg: 1))
            }
        }
    }

    /// Per-frame target update while a segment is moving.
    private func tick() {
        guard let trajectory = activeTrajectory, let geometry = activeGeometry else { return }
        updateDistance()
        let t = CACurrentMediaTime() - activeStart
        let angle = trajectory.angle(at: t)
        let offset = PursuitTrajectory.screenOffsetMeters(angle: angle, distanceM: smoothedDistanceM)
        let ppm = geometry.pointsPerMeter
        let dx = min(max(offset.x * ppm, -halfExtentPt.width), halfExtentPt.width)
        let dy = min(max(offset.y * ppm, -halfExtentPt.height), halfExtentPt.height)
        show(Point2(x: geometry.center.x + dx, y: geometry.center.y - dy), phase: .record)
    }

    /// Low-passed perpendicular eye-to-screen distance, so jitter does not
    /// shake the target.
    private func updateDistance() {
        guard let s = session.latestSample, s.faceDetected, s.isTracked else { return }
        let z = s.eyeMidpoint.z
        guard z > 0.1, z < 1.5 else { return }
        smoothedDistanceM += 0.08 * (z - smoothedDistanceM)
    }

    private enum PauseResult { case completed, violated, cancelled }

    private func pause(_ seconds: Double) async -> PauseResult {
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(Int(seconds * 1000))
        while clock.now < deadline {
            if Task.isCancelled { return .cancelled }
            if violationInSegment { return .violated }
            try? await Task.sleep(for: min(clock.now.duration(to: deadline), .milliseconds(20)))
        }
        return Task.isCancelled ? .cancelled : (violationInSegment ? .violated : .completed)
    }

    private func waitUntilPositioned() async -> Bool {
        while guardViolated {
            if Task.isCancelled { return false }
            show(nil, phase: .idle)
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Seed the distance filter with the current position.
        if let s = session.latestSample, s.faceDetected, s.isTracked, s.eyeMidpoint.z > 0.1 {
            smoothedDistanceM = s.eyeMidpoint.z
        }
        try? await Task.sleep(for: .milliseconds(200))
        return !Task.isCancelled
    }

    private func show(_ target: Point2?, phase: StimulusPhase) {
        currentTarget = target
        session.stimulus = phase == .idle
            ? .idle
            : StimulusState(targetId: activeTargetId, target: target, trialIndex: activeTrial,
                            repetition: nil, phase: phase)
    }

    private func fail(_ message: String) {
        displayLink.stop()
        if session.isRecording { session.endRecording() }
        show(nil, phase: .idle)
        stage = .failed(message)
    }

    // MARK: Analysis

    static func analyze(specs: [PursuitSegmentSpec], samples: [EyeSample], geometry: ScreenGeometry,
                        slow: Double, fast: Double, threshold: Double) -> SmoothPursuitReport {
        var config = PursuitAnalysisConfig()
        config.saccadeThresholdDegPerSec = threshold
        var outcomes: [PursuitSegmentOutcome] = []
        var plot: [PursuitPlotPoint] = []
        var plotTitle = ""

        let targetName = NSLocalizedString("eyeLab.pursuit.chart.target", comment: "Target series")
        let leftName = NSLocalizedString("eyeLab.live.legend.left", comment: "Left eye")
        let rightName = NSLocalizedString("eyeLab.live.legend.right", comment: "Right eye")

        for spec in specs {
            let pursuit = SmoothPursuitAnalysis.pursuitSamples(samples, trialIndex: spec.trialIndex,
                                                               startTime: spec.startTime, geometry: geometry)
            let result = SmoothPursuitAnalysis.analyzeSegment(pursuit,
                                                              directionChangeTimes: spec.trajectory.directionChangeTimes,
                                                              config: config)
            outcomes.append(PursuitSegmentOutcome(spec: spec, result: result))

            // Plot the first horizontal segment (horizontal position over time).
            if plot.isEmpty, spec.path == .horizontal {
                plotTitle = String(format: NSLocalizedString("eyeLab.pursuit.running.label", comment: "%1$@ path at %2$.0f°/s"),
                                   EyeLabText.pursuitPath(spec.path), spec.speed)
                for s in pursuit {
                    if let v = s.target?.x { plot.append(PursuitPlotPoint(t: s.t, value: v, series: targetName)) }
                    if !s.isBlinking, let v = s.left?.x { plot.append(PursuitPlotPoint(t: s.t, value: v, series: leftName)) }
                    if !s.isBlinking, let v = s.right?.x { plot.append(PursuitPlotPoint(t: s.t, value: v, series: rightName)) }
                }
            }
        }
        return SmoothPursuitReport(outcomes: outcomes, plot: plot, plotTitle: plotTitle,
                                   slowSpeed: slow, fastSpeed: fast, saccadeThreshold: threshold)
    }
}

// MARK: - View

struct SmoothPursuitTestView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dismiss) private var dismiss

    @AppStorage(SmoothPursuitSettingsKey.slowSpeed) private var slowSpeed = 10.0
    @AppStorage(SmoothPursuitSettingsKey.fastSpeed) private var fastSpeed = 20.0
    @AppStorage(SmoothPursuitSettingsKey.saccadeThreshold) private var saccadeThreshold = 40.0

    @State private var runner: SmoothPursuitRunner
    @State private var csvURL: URL?
    @State private var showMotionWarning = false

    private let session: FaceTrackingSession

    init(context: EyeLabTestContext, limits: DistanceTiltLimits) {
        self.session = context.session
        _runner = State(initialValue: SmoothPursuitRunner(session: context.session, recorder: context.recorder, limits: limits))
    }

    private var reduceMotion: Bool { settings.reduceMotionOverride || systemReduceMotion }
    private var isImmersive: Bool { runner.stage == .running }

    var body: some View {
        Group {
            switch runner.stage {
            case .intro: intro
            case .positioning: positioning
            case .running: running
            case .analyzing:
                VStack(spacing: 16) {
                    ProgressView()
                    Text(NSLocalizedString("eyeLab.sensor.analyzing", comment: "Analyzing results"))
                    DisclaimerFooter()
                }
                .padding()
            case .results:
                if let report = runner.report {
                    SmoothPursuitResultsView(report: report, csvURL: csvURL, saveError: runner.saveError) {
                        runner.showPositioning()
                    } onDone: {
                        dismiss()
                    }
                }
            case .failed(let message):
                EyeLabFailedView(message: message) { runner.showIntro() }
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.test.pursuit.title", comment: "Smooth pursuit test title"))
        .navigationBarTitleDisplayMode(.inline)
        .eyeLabImmersive(isImmersive)
        .eyeLabTracking(session)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            runner.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: runner.savedRun?.id) {
            csvURL = runner.savedRun.flatMap { try? runner.recorder.exportCSV($0) }
        }
        .alert(NSLocalizedString("eyeLab.pursuit.motionWarning.title", comment: "Reduce Motion warning title"),
               isPresented: $showMotionWarning) {
            Button(NSLocalizedString("eyeLab.pursuit.motionWarning.continue", comment: "Continue anyway")) {
                runner.showPositioning()
            }
            Button(NSLocalizedString("eyeLab.pursuit.motionWarning.cancel", comment: "Do not start"), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("eyeLab.pursuit.motionWarning.body", comment: "Reduce Motion warning body"))
        }
    }

    // MARK: Intro

    private var intro: some View {
        Form {
            Section {
                EyeLabResultCaveat()
                ScreenSetupBanner()
                Text(NSLocalizedString("eyeLab.pursuit.intro.body", comment: "What the pursuit test does"))
                EyeLabStepRow(number: 1, text: NSLocalizedString("eyeLab.pursuit.intro.step1", comment: "Step 1"))
                EyeLabStepRow(number: 2, text: NSLocalizedString("eyeLab.pursuit.intro.step2", comment: "Step 2"))
                EyeLabStepRow(number: 3, text: NSLocalizedString("eyeLab.pursuit.intro.step3", comment: "Step 3"))
            }

            if reduceMotion {
                Section {
                    Label(NSLocalizedString("eyeLab.pursuit.motionWarning.inline", comment: "Reduce Motion is on"),
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Stepper(value: $slowSpeed, in: 2...40, step: 1) {
                    speedLabel(NSLocalizedString("eyeLab.pursuit.config.slow", comment: "Slow speed"), slowSpeed)
                }
                Stepper(value: $fastSpeed, in: 2...60, step: 1) {
                    speedLabel(NSLocalizedString("eyeLab.pursuit.config.fast", comment: "Fast speed"), fastSpeed)
                }
                Stepper(value: $saccadeThreshold, in: 20...150, step: 5) {
                    speedLabel(NSLocalizedString("eyeLab.pursuit.config.threshold", comment: "Saccade threshold"), saccadeThreshold)
                }
                Button(NSLocalizedString("eyeLab.pursuit.config.reset", comment: "Reset to defaults")) {
                    slowSpeed = 10
                    fastSpeed = 20
                    saccadeThreshold = 40
                }
            } header: {
                Text(NSLocalizedString("eyeLab.pursuit.config.header", comment: "Settings section"))
            } footer: {
                Text(NSLocalizedString("eyeLab.pursuit.config.footer", comment: "Explains the settings"))
            }

            if let error = session.errorMessage {
                Text(error).foregroundStyle(.orange).font(.callout)
            }

            Section {
                Button {
                    if reduceMotion { showMotionWarning = true } else { runner.showPositioning() }
                } label: {
                    Text(NSLocalizedString("eyeLab.sensor.intro.continue", comment: "Continue"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .listRowBackground(Color.clear)
            }

            Section {
                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private func speedLabel(_ title: String, _ value: Double) -> some View {
        LabeledContent(title) {
            Text(String(format: "%.0f°/s", value)).monospacedDigit()
        }
    }

    // MARK: Positioning

    private var positioning: some View {
        let status = runner.limits.evaluate(session.latestSample)
        return VStack(spacing: 24) {
            Spacer()
            Image(systemName: "iphone.gen3")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(NSLocalizedString("eyeLab.sensor.position.instructions", comment: "Hold the phone at 40 cm, level"))
                .multilineTextAlignment(.center)
            PositionReadout(sample: session.latestSample, limits: runner.limits)
            Text(EyeLabText.guardMessage(status))
                .font(.headline)
                .foregroundStyle(status == .ok ? .green : .orange)
            Spacer()
            Button {
                runner.start(slowSpeed: slowSpeed, fastSpeed: max(fastSpeed, slowSpeed), saccadeThreshold: saccadeThreshold)
            } label: {
                Text(NSLocalizedString("eyeLab.sensor.position.start", comment: "Start the test"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(status != .ok)
            Button(NSLocalizedString("eyeLab.sensor.position.back", comment: "Back to instructions")) {
                runner.showIntro()
            }
            DisclaimerFooter()
        }
        .padding()
    }

    // MARK: Running

    private var running: some View {
        ZStack {
            Color(white: 0.12)

            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin
                if let target = runner.currentTarget {
                    Circle()
                        .fill(.white)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().fill(.red).frame(width: 4, height: 4))
                        .position(x: CGFloat(target.x) - origin.x, y: CGFloat(target.y) - origin.y)
                }
            }
            .accessibilityHidden(true)

            VStack {
                HStack {
                    Button {
                        runner.cancel()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .accessibilityLabel(NSLocalizedString("eyeLab.sensor.running.cancel", comment: "Cancel the test"))
                    Spacer()
                    Text(runner.currentLabel)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                    ProgressView(value: runner.progress)
                        .tint(.white.opacity(0.5))
                        .frame(width: 80)
                }
                Spacer()
                Text(NSLocalizedString("eyeLab.pursuit.running.hint", comment: "Follow the dot with your eyes only"))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
                DisclaimerFooter().opacity(0.4)
            }
            .padding()
        }
        .ignoresSafeArea()
        .distanceTiltGuard(runner.limits, session: session, isViolated: $runner.guardViolated)
    }
}

// MARK: - Results

struct SmoothPursuitResultsView: View {
    let report: SmoothPursuitReport
    let csvURL: URL?
    let saveError: String?
    let onRunAgain: () -> Void
    let onDone: () -> Void

    var body: some View {
        List {
            Section {
                EyeLabResultCaveat()
                Text(NSLocalizedString("eyeLab.pursuit.result.explain", comment: "How to read gain"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.gain.left"), value: report.gainLeft, unit: "")
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.gain.right"), value: report.gainRight, unit: "")
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.saccades.left"), value: Double(report.saccadesLeft), unit: "", decimals: 0)
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.saccades.right"), value: Double(report.saccadesRight), unit: "", decimals: 0)
            } header: {
                Text(NSLocalizedString("eyeLab.pursuit.result.perEye", comment: "Per eye section"))
            } footer: {
                Text(String(format: NSLocalizedString("eyeLab.pursuit.result.saccadeFooter", comment: "Saccade candidates explanation, %.0f threshold"),
                            report.saccadeThreshold))
            }

            Section {
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.si.gain"), value: report.gainSymmetry, unit: "%")
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.si.saccades"), value: report.saccadeSymmetry, unit: "%")
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.gain.leftward"), value: report.gainLeftward, unit: "")
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.gain.rightward"), value: report.gainRightward, unit: "")
                EyeLabMetricRow(title: EyeLabText.metricName("pursuit.si.direction"), value: report.directionSymmetry, unit: "%")
            } header: {
                Text(NSLocalizedString("eyeLab.pursuit.result.symmetry", comment: "Symmetry section"))
            } footer: {
                Text(NSLocalizedString("eyeLab.pursuit.result.symmetryFooter", comment: "Symmetry index explanation"))
            }

            Section {
                EyeLabMetricRow(title: String(format: NSLocalizedString("eyeLab.pursuit.result.gainAtSpeed", comment: "Gain at %.0f°/s"), report.slowSpeed),
                                value: report.gain(atSpeed: report.slowSpeed), unit: "")
                EyeLabMetricRow(title: String(format: NSLocalizedString("eyeLab.pursuit.result.gainAtSpeed", comment: "Gain at %.0f°/s"), report.fastSpeed),
                                value: report.gain(atSpeed: report.fastSpeed), unit: "")
                ForEach(report.outcomes) { outcome in
                    segmentRow(outcome)
                }
            } header: {
                Text(NSLocalizedString("eyeLab.pursuit.result.segments", comment: "Segments section"))
            }

            if !report.plot.isEmpty {
                Section {
                    Chart(report.plot) { point in
                        LineMark(x: .value(NSLocalizedString("eyeLab.pursuit.chart.time", comment: "Time axis"), point.t),
                                 y: .value(NSLocalizedString("eyeLab.pursuit.chart.position", comment: "Position axis"), point.value))
                            .foregroundStyle(by: .value(NSLocalizedString("eyeLab.pursuit.chart.series", comment: "Series"), point.series))
                            .interpolationMethod(.linear)
                    }
                    .chartXAxisLabel("s")
                    .chartYAxisLabel("°")
                    .frame(height: 220)
                } header: {
                    Text(report.plotTitle)
                } footer: {
                    Text(NSLocalizedString("eyeLab.pursuit.chart.footer", comment: "Chart explanation"))
                }
            }

            EyeLabResultActions(csvURL: csvURL, saveError: saveError, onRunAgain: onRunAgain, onDone: onDone)

            Section {
                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private func segmentRow(_ o: PursuitSegmentOutcome) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(format: NSLocalizedString("eyeLab.pursuit.running.label", comment: "%1$@ path at %2$.0f°/s"),
                        EyeLabText.pursuitPath(o.spec.path), o.spec.speed))
                .font(.subheadline)
            Text(String(format: NSLocalizedString("eyeLab.pursuit.result.segmentDetail", comment: "Gain L/R and saccade candidates L/R"),
                        gainText(o.result.left.gain), gainText(o.result.right.gain),
                        o.result.left.saccadeCandidates, o.result.right.saccadeCandidates))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func gainText(_ g: Double?) -> String {
        g.map { String(format: "%.2f", $0) } ?? "–"
    }
}
