// NPCTestView.swift
// Visual Snow Solace
//
// Experimental hybrid near point of convergence (NPC) test. A tiny letter
// that changes about once a second sits at the centre of the screen, so
// the user has to keep it clear. Starting at arm's length the user slowly
// brings the phone toward the nose (pace guide ~2–3 cm/s), taps "Doubled"
// at the break, then pulls back and taps "Single again" at recovery. The
// ARKit distance is recorded at each tap.
//
// In parallel the vergence estimate is logged against distance and the
// distance where tracking was lost is flagged: the TrueDepth camera may
// lose the face before a typical NPC is reached, so taps made without
// tracking are reported as "at or nearer than the last tracked distance".
// 3 repetitions; the results show mean break / recovery and whether the
// break receded across repetitions (fatigue).

import Charts
import Observation
import SwiftUI
import UIKit

struct NPCTest: EyeLabTest {
    static let testId = "nearPointOfConvergence"

    var id: String { Self.testId }
    var title: String { NSLocalizedString("eyeLab.test.npc.title", comment: "NPC test title") }
    var description: String { NSLocalizedString("eyeLab.test.npc.description", comment: "NPC test description") }
    var systemImage: String { "arrow.down.right.and.arrow.up.left" }
    var requiredSetup: EyeLabSetupRequirements { [.faceTracking] }
    /// Distance changes throughout this test.
    var targetDistanceCm: Double? { nil }
    /// Roll only: the distance changes throughout this test.
    var guardLimits: DistanceTiltLimits? { .npc }

    func makeView(context: EyeLabTestContext) -> AnyView {
        AnyView(NPCTestView(context: context))
    }
}

// MARK: - Runner

@Observable
final class NPCRunner {

    enum Stage: Equatable {
        case intro
        case ready
        case approach
        case recede
        case results
        case failed(String)
    }

    static let repetitions = 3
    /// Sloan letters: similar legibility, easy to tell apart.
    static let letters = Array("CDHKNORSVZ")
    static let letterInterval: Duration = .milliseconds(1000)

    static let approachTargetId = "npc.approach"
    static let recedeTargetId = "npc.recede"

    private(set) var stage: Stage = .intro
    private(set) var repIndex = 0
    private(set) var letter: Character = "H"
    private(set) var reps: [NPCRepetition] = []
    private(set) var savedRun: EyeLabRun?
    private(set) var saveError: String?
    private(set) var vergenceCurve: [NPCVergencePoint] = []

    /// Roll-only guard (DistanceTiltLimits.npc) on the smoothed roll, with
    /// hysteresis. Distance is not limited: it changes throughout the test.
    private(set) var rollGuard = GuardEvaluator(limits: .npc)

    /// Live readouts.
    private(set) var currentDistanceCm: Double?
    private(set) var lastTrackedCm: Double?
    private(set) var speedCmPerSec: Double?

    let session: FaceTrackingSession
    let recorder: EyeLabRecorder

    @ObservationIgnored private var letterTask: Task<Void, Never>?
    @ObservationIgnored private var speedTimes: [Double] = []
    @ObservationIgnored private var speedDistances: [Double] = []
    @ObservationIgnored private var pendingBreak: NPCTapDistance?
    @ObservationIgnored private var pendingApproachSamples: [EyeSample] = []
    @ObservationIgnored private var runGeometry: ScreenGeometry?

    init(session: FaceTrackingSession, recorder: EyeLabRecorder) {
        self.session = session
        self.recorder = recorder
    }

    var isTooFast: Bool { (speedCmPerSec ?? 0) > NPCPace.tooFastCmPerSec }

    // MARK: Live samples

    /// Called for every new ARKit sample.
    func onSample() {
        rollGuard.update(session.latestSample)
        guard let s = session.latestSample else { return }
        if s.faceDetected && s.isTracked && s.distanceCm > 0 {
            currentDistanceCm = s.distanceCm
            lastTrackedCm = s.distanceCm
            speedTimes.append(s.frameTimestamp)
            speedDistances.append(s.distanceCm)
            while let first = speedTimes.first, s.frameTimestamp - first > NPCPace.windowS {
                speedTimes.removeFirst()
                speedDistances.removeFirst()
            }
            let v = NPCAnalysis.approachSpeed(times: speedTimes, distances: speedDistances)
            // Toward the face during the approach, away during recovery.
            speedCmPerSec = v.map { stage == .recede ? -$0 : $0 }
        } else {
            currentDistanceCm = nil
            speedTimes.removeAll()
            speedDistances.removeAll()
            speedCmPerSec = nil
        }
    }

    // MARK: Flow

    func showIntro() { stage = .intro }

    func showReady() {
        if stage == .intro || stage == .results {
            reps = []
            repIndex = 0
            savedRun = nil
            saveError = nil
            vergenceCurve = []
        }
        stage = .ready
    }

    /// Head roll over the NPC limit (smoothed, with hysteresis).
    var isTilted: Bool { rollGuard.status == .tilted }

    var canStartRep: Bool {
        guard let s = session.latestSample else { return false }
        return s.faceDetected && s.isTracked && !isTilted
    }

    func startRep() {
        guard canStartRep else { return }
        if repIndex == 0 {
            runGeometry = session.geometry
            session.beginRecording()
        }
        pendingBreak = nil
        setStimulus(Self.approachTargetId)
        stage = .approach
        startLetters()
    }

    /// "Doubled" (break) or "Still single at my nose" (no break).
    func reportBreak(doubled: Bool) {
        guard stage == .approach else { return }
        pendingApproachSamples = samples(for: Self.approachTargetId)
        if doubled {
            pendingBreak = tapDistance()
            setStimulus(Self.recedeTargetId)
            stage = .recede
        } else {
            completeRep(breakDistance: nil, recovery: nil)
        }
    }

    /// "Single again" (recovery).
    func reportRecovery() {
        guard stage == .recede else { return }
        completeRep(breakDistance: pendingBreak, recovery: tapDistance())
    }

    func cancel() {
        stopLetters()
        if session.isRecording { session.endRecording() }
        session.stimulus = .idle
        if stage == .approach || stage == .recede { stage = .intro }
    }

    private func tapDistance() -> NPCTapDistance {
        let s = session.latestSample
        let tracked = (s?.faceDetected ?? false) && (s?.isTracked ?? false) && (s?.distanceCm ?? 0) > 0
        return NPCTapDistance(trackedCm: tracked ? s?.distanceCm : nil, lastTrackedCm: lastTrackedCm)
    }

    private func completeRep(breakDistance: NPCTapDistance?, recovery: NPCTapDistance?) {
        let approach = pendingApproachSamples
        let tracking = NPCAnalysis.lastTrackedDistance(approach)
        let pace = NPCAnalysis.paceStatistics(approach)
        reps.append(NPCRepetition(index: repIndex, breakDistance: breakDistance, recoveryDistance: recovery,
                                  lastTrackedApproachCm: tracking.distanceCm, trackingLost: tracking.lost,
                                  meanApproachSpeedCmPerSec: pace.mean, tooFastFraction: pace.tooFastFraction))
        pendingApproachSamples = []
        stopLetters()
        session.stimulus = .idle
        repIndex += 1
        if repIndex >= Self.repetitions {
            finish()
        } else {
            stage = .ready
        }
    }

    private func samples(for targetId: String) -> [EyeSample] {
        session.recordedSamples.filter { $0.stimulus.trialIndex == repIndex && $0.stimulus.targetId == targetId }
    }

    private func setStimulus(_ targetId: String) {
        session.stimulus = StimulusState(targetId: targetId,
                                         target: session.geometry?.center,
                                         trialIndex: repIndex, repetition: repIndex, phase: .record)
    }

    private func finish() {
        let samples = session.isRecording ? session.endRecording() : []
        vergenceCurve = NPCAnalysis.vergenceByDistance(samples.filter { $0.stimulus.targetId == Self.approachTargetId })
        if let run = EyeLabRunFactory.make(testId: NPCTest.testId, session: session, geometry: runGeometry,
                                           metrics: NPCAnalysis.metrics(reps), samples: samples) {
            let result = EyeLabRunFactory.save(run, recorder: recorder)
            savedRun = result.run
            saveError = result.error
        }
        stage = .results
    }

    // MARK: Letters

    private func startLetters() {
        stopLetters()
        nextLetter()
        letterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.letterInterval)
                if Task.isCancelled { return }
                self?.nextLetter()
            }
        }
    }

    private func stopLetters() {
        letterTask?.cancel()
        letterTask = nil
    }

    private func nextLetter() {
        var next = Self.letters.randomElement() ?? "H"
        while next == letter { next = Self.letters.randomElement() ?? "H" }
        letter = next
    }
}

// MARK: - View

struct NPCTestView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var runner: NPCRunner
    @State private var csvURL: URL?

    private let session: FaceTrackingSession

    init(context: EyeLabTestContext) {
        self.session = context.session
        _runner = State(initialValue: NPCRunner(session: context.session, recorder: context.recorder))
    }

    private var isImmersive: Bool { runner.stage == .approach || runner.stage == .recede }

    var body: some View {
        Group {
            switch runner.stage {
            case .intro: intro
            case .ready: ready
            case .approach, .recede: running
            case .results:
                NPCResultsView(reps: runner.reps, vergence: runner.vergenceCurve,
                               csvURL: csvURL, saveError: runner.saveError) {
                    runner.showReady()
                } onDone: {
                    dismiss()
                }
            case .failed(let message):
                EyeLabFailedView(message: message) { runner.showIntro() }
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.test.npc.title", comment: "NPC test title"))
        .navigationBarTitleDisplayMode(.inline)
        .eyeLabImmersive(isImmersive)
        .eyeLabTracking(session)
        .onChange(of: session.latestSample?.frameTimestamp) { runner.onSample() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            runner.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: runner.savedRun?.id) {
            csvURL = runner.savedRun.flatMap { try? runner.recorder.exportCSV($0) }
        }
    }

    // MARK: Intro

    private var intro: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                EyeLabResultCaveat()
                ScreenSetupBanner()
                Text(NSLocalizedString("eyeLab.npc.intro.body", comment: "What the NPC test does"))
                VStack(alignment: .leading, spacing: 10) {
                    EyeLabStepRow(number: 1, text: NSLocalizedString("eyeLab.npc.intro.step1", comment: "Step 1"))
                    EyeLabStepRow(number: 2, text: NSLocalizedString("eyeLab.npc.intro.step2", comment: "Step 2"))
                    EyeLabStepRow(number: 3, text: NSLocalizedString("eyeLab.npc.intro.step3", comment: "Step 3"))
                    EyeLabStepRow(number: 4, text: NSLocalizedString("eyeLab.npc.intro.step4", comment: "Step 4"))
                }
                Text(NSLocalizedString("eyeLab.npc.intro.trackingNote", comment: "TrueDepth may lose the face up close"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let error = session.errorMessage {
                    Text(error).foregroundStyle(.orange).font(.callout)
                }
                Button {
                    runner.showReady()
                } label: {
                    Text(NSLocalizedString("eyeLab.sensor.intro.continue", comment: "Continue"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                DisclaimerFooter().frame(maxWidth: .infinity)
            }
            .padding()
        }
    }

    // MARK: Ready

    private var ready: some View {
        VStack(spacing: 24) {
            Spacer()
            Text(String(format: NSLocalizedString("eyeLab.npc.ready.rep", comment: "Repetition %1$d of %2$d"),
                        runner.repIndex + 1, NPCRunner.repetitions))
                .font(.title3.bold())
            Text(NSLocalizedString("eyeLab.npc.ready.instructions", comment: "Hold the phone at arm's length"))
                .multilineTextAlignment(.center)
            distanceReadout
            tiltWarning
            Spacer()
            Button {
                runner.startRep()
            } label: {
                Text(NSLocalizedString("eyeLab.npc.ready.start", comment: "Start moving closer"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!runner.canStartRep)
            DisclaimerFooter()
        }
        .padding()
    }

    // MARK: Running

    private var letterSize: CGFloat {
        // About 1.5 mm cap height (≈ 0.7 of the font size).
        let ppmm = (session.geometry?.pointsPerMeter ?? 6000) / 1000
        return CGFloat(max(9, 1.5 * ppmm / 0.7))
    }

    private var running: some View {
        ZStack {
            Color.white

            Text(String(runner.letter))
                .font(.system(size: letterSize, weight: .bold, design: .default))
                .foregroundStyle(.black)
                .accessibilityLabel(NSLocalizedString("eyeLab.npc.letter.accessibility", comment: "Small target letter"))

            VStack(spacing: 12) {
                HStack {
                    Button {
                        runner.cancel()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .foregroundStyle(.gray.opacity(0.6))
                    }
                    .accessibilityLabel(NSLocalizedString("eyeLab.sensor.running.cancel", comment: "Cancel the test"))
                    Spacer()
                    Text(String(format: NSLocalizedString("eyeLab.npc.ready.rep", comment: "Repetition %1$d of %2$d"),
                                runner.repIndex + 1, NPCRunner.repetitions))
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
                distanceReadout
                tiltWarning
                PaceGauge(speed: runner.speedCmPerSec, tooFast: runner.isTooFast)
                Spacer()
                runningButtons
                DisclaimerFooter().opacity(0.5)
            }
            .padding()
            .padding(.vertical, 24)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder
    private var runningButtons: some View {
        if runner.stage == .approach {
            Text(NSLocalizedString("eyeLab.npc.approach.instructions", comment: "Move closer slowly, tap Doubled"))
                .font(.caption)
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
            Button {
                runner.reportBreak(doubled: true)
            } label: {
                Text(NSLocalizedString("eyeLab.npc.doubled", comment: "Doubled button"))
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            Button(NSLocalizedString("eyeLab.npc.noBreak", comment: "Reached nose, still single")) {
                runner.reportBreak(doubled: false)
            }
            .font(.callout)
        } else {
            Text(NSLocalizedString("eyeLab.npc.recede.instructions", comment: "Move away slowly, tap Single again"))
                .font(.caption)
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
            Button {
                runner.reportRecovery()
            } label: {
                Text(NSLocalizedString("eyeLab.npc.single", comment: "Single again button"))
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
        }
    }

    /// Shown while the smoothed head roll is over DistanceTiltLimits.npc.
    @ViewBuilder
    private var tiltWarning: some View {
        if runner.isTilted, let roll = session.latestSample?.guardRollDeg {
            Label(String(format: NSLocalizedString("eyeLab.npc.tilted", comment: "Head tilted warning, %1$.1f° roll, %2$.0f° limit"),
                         roll, DistanceTiltLimits.npc.maxRollDeg),
                  systemImage: "level")
                .font(.caption)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
        }
    }

    private var distanceReadout: some View {
        VStack(spacing: 2) {
            Text(NSLocalizedString("eyeLab.readout.distance", comment: "Distance readout label"))
                .font(.caption)
                .foregroundStyle(.gray)
            if let d = runner.currentDistanceCm {
                Text(String(format: "%.1f cm", d))
                    .font(.title.monospacedDigit().bold())
                    .foregroundStyle(.primary)
            } else {
                Text("–").font(.title.bold())
                if let last = runner.lastTrackedCm {
                    Text(String(format: NSLocalizedString("eyeLab.npc.notTracked", comment: "Face not tracked, last tracked %.1f cm"), last))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pace gauge

/// Horizontal speed bar: green band = 2–3 cm/s, orange beyond 4 cm/s.
private struct PaceGauge: View {
    let speed: Double?
    let tooFast: Bool

    private let maxSpeed = 6.0

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let w = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.2))
                    Rectangle()
                        .fill(Color.green.opacity(0.35))
                        .frame(width: w * (NPCPace.targetMaxCmPerSec - NPCPace.targetMinCmPerSec) / maxSpeed)
                        .offset(x: w * NPCPace.targetMinCmPerSec / maxSpeed)
                    Rectangle()
                        .fill(Color.orange.opacity(0.3))
                        .frame(width: w * (maxSpeed - NPCPace.tooFastCmPerSec) / maxSpeed)
                        .offset(x: w * NPCPace.tooFastCmPerSec / maxSpeed)
                    if let speed {
                        Circle()
                            .fill(tooFast ? Color.orange : Color.blue)
                            .frame(width: 14, height: 14)
                            .offset(x: w * min(max(speed, 0), maxSpeed) / maxSpeed - 7)
                    }
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            Text(label)
                .font(.caption.bold())
                .foregroundStyle(tooFast ? .orange : .gray)
        }
        .frame(maxWidth: 280)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        if tooFast { return NSLocalizedString("eyeLab.npc.pace.tooFast", comment: "Too fast, slow down") }
        guard let speed else { return NSLocalizedString("eyeLab.npc.pace.target", comment: "Aim for 2-3 cm per second") }
        return String(format: NSLocalizedString("eyeLab.npc.pace.value", comment: "Current speed %.1f cm/s, target 2-3"), speed)
    }
}

// MARK: - Results

struct NPCResultsView: View {
    let reps: [NPCRepetition]
    let vergence: [NPCVergencePoint]
    let csvURL: URL?
    let saveError: String?
    let onRunAgain: () -> Void
    let onDone: () -> Void

    private var breaks: [Double] { reps.compactMap { $0.breakDistance?.effectiveCm } }
    private var recoveries: [Double] { reps.compactMap { $0.recoveryDistance?.effectiveCm } }
    private var hasUpperBounds: Bool {
        reps.contains { $0.breakDistance?.isUpperBound == true || $0.recoveryDistance?.isUpperBound == true }
    }

    var body: some View {
        List {
            Section {
                EyeLabResultCaveat()
            }

            Section {
                EyeLabMetricRow(title: EyeLabText.metricName("npc.break.mean"), value: EyeLabMath.mean(breaks), unit: "cm", decimals: 1)
                EyeLabMetricRow(title: EyeLabText.metricName("npc.break.sd"), value: EyeLabMath.standardDeviation(breaks), unit: "cm", decimals: 1)
                EyeLabMetricRow(title: EyeLabText.metricName("npc.recovery.mean"), value: EyeLabMath.mean(recoveries), unit: "cm", decimals: 1)
                EyeLabMetricRow(title: EyeLabText.metricName("npc.lastTracked"),
                                value: reps.compactMap(\.lastTrackedApproachCm).min(), unit: "cm", decimals: 1)
                Text(fatigueText)
                    .font(.callout)
            } header: {
                Text(NSLocalizedString("eyeLab.npc.result.summary", comment: "Summary section"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if hasUpperBounds {
                        Text(NSLocalizedString("eyeLab.npc.result.upperBoundNote", comment: "Some taps were made without tracking"))
                    }
                    Text(NSLocalizedString("eyeLab.npc.result.trackingNote", comment: "TrueDepth may lose the face before NPC"))
                }
            }

            Section {
                ForEach(reps) { rep in
                    repRow(rep)
                }
            } header: {
                Text(NSLocalizedString("eyeLab.npc.result.reps", comment: "Repetitions section"))
            }

            if vergence.count > 1 {
                Section {
                    Chart(vergence) { point in
                        LineMark(x: .value(NSLocalizedString("eyeLab.readout.distance", comment: "Distance"), point.distanceCm),
                                 y: .value(NSLocalizedString("eyeLab.live.vergence", comment: "Vergence"), point.vergenceDeg))
                        PointMark(x: .value(NSLocalizedString("eyeLab.readout.distance", comment: "Distance"), point.distanceCm),
                                  y: .value(NSLocalizedString("eyeLab.live.vergence", comment: "Vergence"), point.vergenceDeg))
                            .symbolSize(20)
                    }
                    .chartXAxisLabel("cm")
                    .chartYAxisLabel("°")
                    .frame(height: 200)
                } header: {
                    Text(NSLocalizedString("eyeLab.npc.result.vergence", comment: "Vergence vs distance chart"))
                } footer: {
                    Text(NSLocalizedString("eyeLab.npc.result.vergence.footer", comment: "Vergence estimate is noisy"))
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

    private var fatigueText: String {
        guard let trend = NPCAnalysis.fatigueTrend(breaksCm: breaks) else {
            return NSLocalizedString("eyeLab.npc.result.fatigue.unknown", comment: "Not enough breaks for a trend")
        }
        let format = trend.worsened
            ? NSLocalizedString("eyeLab.npc.result.fatigue.worse", comment: "Break receded across reps, %+.1f cm per rep")
            : NSLocalizedString("eyeLab.npc.result.fatigue.stable", comment: "Break stable across reps, %+.1f cm per rep")
        return String(format: format, trend.slopeCmPerRep)
    }

    private func repRow(_ rep: NPCRepetition) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: NSLocalizedString("eyeLab.npc.ready.rep", comment: "Repetition %1$d of %2$d"),
                        rep.index + 1, NPCRunner.repetitions))
                .font(.subheadline.bold())
            if rep.reachedNoseWithoutBreak {
                Text(NSLocalizedString("eyeLab.npc.result.noBreak", comment: "No break reported"))
                    .font(.caption)
            } else {
                Text(String(format: NSLocalizedString("eyeLab.npc.result.break", comment: "Break: %@"), tapText(rep.breakDistance)))
                    .font(.caption.monospacedDigit())
                Text(String(format: NSLocalizedString("eyeLab.npc.result.recovery", comment: "Recovery: %@"), tapText(rep.recoveryDistance)))
                    .font(.caption.monospacedDigit())
            }
            if let last = rep.lastTrackedApproachCm {
                Text(String(format: rep.trackingLost
                            ? NSLocalizedString("eyeLab.npc.result.lostAt", comment: "Tracking lost after %.1f cm")
                            : NSLocalizedString("eyeLab.npc.result.nearestTracked", comment: "Nearest tracked %.1f cm"), last))
                    .font(.caption)
                    .foregroundStyle(rep.trackingLost ? .orange : .secondary)
            }
            if let pace = rep.meanApproachSpeedCmPerSec {
                Text(String(format: NSLocalizedString("eyeLab.npc.result.pace", comment: "Mean pace %.1f cm/s, %.0f%% too fast"),
                            pace, rep.tooFastFraction * 100))
                    .font(.caption)
                    .foregroundStyle(rep.tooFastFraction > 0.25 ? .orange : .secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func tapText(_ tap: NPCTapDistance?) -> String {
        guard let tap, let cm = tap.effectiveCm else { return "–" }
        if tap.isUpperBound {
            return String(format: NSLocalizedString("eyeLab.npc.result.upperBound", comment: "At or nearer than %.1f cm (not tracked)"), cm)
        }
        return String(format: "%.1f cm", cm)
    }
}
