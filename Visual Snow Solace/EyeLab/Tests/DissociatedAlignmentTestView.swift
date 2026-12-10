// DissociatedAlignmentTestView.swift
// Visual Snow Solace
//
// Experimental dissociated alignment test (needs anaglyph glasses).
// On a black screen one eye sees a line (leftEyeColor) and the other eye a
// dot (rightEyeColor), so the two eyes cannot fuse a shared target. The
// user drags the dot until it appears centred on the line: first a
// vertical line (horizontal offset → eso / exo), then a horizontal line
// (vertical offset → hyper L / R), 3 trials each with a random starting
// offset. The on-screen offset is converted to prism dioptres with the
// physical screen scale and the live ARKit distance at the moment of
// confirmation. A near block at 25 cm can follow the 40 cm block.
//
// Input is frozen (not just dimmed) whenever distance or head roll leave
// the limits (±2 cm, smoothed |roll| ≤ 4° with hysteresis; see
// DistanceTiltLimits.dissociatedAlignment). Smaller rolls are corrected:
// at confirmation the measured offset is rotated into head axes using the
// smoothed roll (DissociatedAlignmentMath.rollCorrectedOffset); raw and
// corrected values are stored, corrected values reported.

import Observation
import SwiftUI
import UIKit

struct DissociatedAlignmentTest: EyeLabTest {
    static let testId = "dissociatedAlignment"

    var id: String { Self.testId }
    var title: String { NSLocalizedString("eyeLab.test.alignment.title", comment: "Dissociated alignment test title") }
    var description: String { NSLocalizedString("eyeLab.test.alignment.description", comment: "Dissociated alignment test description") }
    var systemImage: String { "plus.viewfinder" }
    var requiredSetup: EyeLabSetupRequirements { [.faceTracking, .anaglyph, .physicalScale] }
    var targetDistanceCm: Double? { AlignmentBlock.far.targetDistanceCm }
    var guardLimits: DistanceTiltLimits? { AlignmentBlock.far.limits }

    func makeView(context: EyeLabTestContext) -> AnyView {
        AnyView(DissociatedAlignmentTestView(context: context))
    }
}

// MARK: - Runner

@Observable
final class DissociatedAlignmentRunner {

    enum Stage: Equatable {
        case intro
        case positioning
        case trial
        case blockDone
        case results
        case failed(String)
    }

    static let trialsPerAxis = 3
    /// Fine-adjust step, points.
    static let stepPt = 1.0

    private(set) var stage: Stage = .intro
    private(set) var block: AlignmentBlock = .far
    private(set) var axis: AlignmentAxis = .horizontal
    private(set) var trialIndex = 0
    /// Dot minus line: +x = viewer's right (horizontal axis), +y = up (vertical axis).
    private(set) var offsetPt: Double = 0
    private(set) var trials: [AlignmentTrial] = []
    private(set) var savedRun: EyeLabRun?
    private(set) var saveError: String?

    /// Debounced guard state from `.distanceTiltGuard`.
    var guardViolated = false
    /// Undebounced status with roll hysteresis, updated every sample.
    private(set) var guardEvaluator = GuardEvaluator(limits: AlignmentBlock.far.limits)

    /// Centre of the drawing area in window points (set by the view).
    var canvasCenter = Point2(x: 0, y: 0)
    /// Half the drawing area, points (set by the view).
    var canvasHalfWidth: Double = 150
    var canvasHalfHeight: Double = 300

    /// Largest |offset| that keeps the dot on screen (and on the line), points.
    var maxOffsetPt: Double {
        axis == .horizontal ? max(20, canvasHalfWidth - 20) : max(20, canvasHalfHeight * 0.7 - 20)
    }

    /// The eye that sees the dot (rightEyeColor). The palette already applies
    /// the lens swap, so this is always the right eye.
    let dotEye: EyeSide = .right

    let session: FaceTrackingSession
    let recorder: EyeLabRecorder

    @ObservationIgnored private var startOffsetPt: Double = 0
    @ObservationIgnored private var trialStart = Date()
    @ObservationIgnored private var globalTrialCounter = 0
    @ObservationIgnored private var dragStartOffset: Double?
    @ObservationIgnored private var appliedGeometry: ScreenGeometry?

    init(session: FaceTrackingSession, recorder: EyeLabRecorder) {
        self.session = session
        self.recorder = recorder
    }

    var limits: DistanceTiltLimits { block.limits }

    /// Undebounced status (smoothed roll, hysteresis), so input freezes the
    /// moment the user leaves range.
    var isInputFrozen: Bool {
        guardViolated || guardEvaluator.status != .ok
    }

    /// Called for every new ARKit sample.
    func onSample() {
        if guardEvaluator.limits != limits { guardEvaluator.reset(limits: limits) }
        guardEvaluator.update(session.latestSample)
    }

    var pointsPerMM: Double? {
        session.geometry.map { $0.pointsPerMeter / 1000 }
    }

    // MARK: Flow

    func showIntro() { stage = .intro }

    func showPositioning(_ block: AlignmentBlock) {
        self.block = block
        stage = .positioning
    }

    /// Starts the current block (horizontal axis, trial 1).
    func startBlock() {
        if block == .far {
            trials = []
            savedRun = nil
            saveError = nil
            globalTrialCounter = 0
            session.beginRecording()
        } else if !session.isRecording {
            session.beginRecording()
        }
        appliedGeometry = session.geometry
        axis = .horizontal
        trialIndex = 0
        beginTrial()
        stage = .trial
    }

    func cancel() {
        if session.isRecording { session.endRecording() }
        session.stimulus = .idle
        if stage == .trial || stage == .positioning { stage = .intro }
    }

    private func beginTrial() {
        var rng = SystemRandomNumberGenerator()
        let start = DissociatedAlignmentMath.randomStartOffset(pointsPerMM: pointsPerMM ?? 6, using: &rng)
        startOffsetPt = min(max(start, -maxOffsetPt), maxOffsetPt)
        offsetPt = startOffsetPt
        trialStart = Date()
        publishStimulus()
    }

    // MARK: Input

    func dragChanged(translation: CGSize) {
        guard !isInputFrozen else {
            dragStartOffset = nil
            return
        }
        if dragStartOffset == nil { dragStartOffset = offsetPt }
        let delta = axis == .horizontal ? Double(translation.width) : -Double(translation.height)
        setOffset((dragStartOffset ?? offsetPt) + delta)
    }

    func dragEnded() {
        dragStartOffset = nil
    }

    /// Moves the dot by `steps` fine steps (+ = right / up).
    func nudge(_ steps: Double) {
        guard !isInputFrozen else { return }
        setOffset(offsetPt + steps * Self.stepPt)
    }

    private func setOffset(_ value: Double) {
        offsetPt = min(max(value, -maxOffsetPt), maxOffsetPt)
        publishStimulus()
    }

    /// Dot centre in window points.
    var dotPosition: Point2 {
        axis == .horizontal
            ? Point2(x: canvasCenter.x + offsetPt, y: canvasCenter.y)
            : Point2(x: canvasCenter.x, y: canvasCenter.y - offsetPt)
    }

    private func publishStimulus() {
        session.stimulus = StimulusState(
            targetId: "align.\(block.rawValue).\(axis == .horizontal ? "h" : "v")",
            target: dotPosition,
            trialIndex: globalTrialCounter,
            repetition: trialIndex,
            phase: .record)
    }

    // MARK: Confirm

    var canConfirm: Bool {
        guard !isInputFrozen, let s = session.latestSample, s.faceDetected, s.isTracked else { return false }
        return pointsPerMM != nil
    }

    func confirm() {
        guard canConfirm, let sample = session.latestSample, let ppmm = pointsPerMM else { return }
        if let key = appliedGeometry?.screenKey, let now = session.geometry?.screenKey, key != now {
            fail(NSLocalizedString("eyeLab.sensor.error.screenChanged", comment: "Screen size changed during the test"))
            return
        }
        let trialSamples = session.recordedSamples.filter { $0.stimulus.trialIndex == globalTrialCounter }
        let roll = DissociatedAlignmentAnalysis.rollStatistics(trialSamples)
        var trial = AlignmentTrial(block: block, axis: axis, index: trialIndex, dotEye: dotEye,
                                   startOffsetPt: startOffsetPt, finalOffsetPt: offsetPt,
                                   pointsPerMM: ppmm, distanceCmAtConfirm: sample.distanceCm,
                                   rollAtConfirmDeg: sample.headRollDeg,
                                   rollMeanDeg: roll.mean, rollSDDeg: roll.sd,
                                   durationS: Date().timeIntervalSince(trialStart))
        // Rotate the offset into head axes with the smoothed roll (≤ 4° here).
        trial.applyRollCorrection(headRollDeg: sample.guardRollDeg)
        trials.append(trial)
        globalTrialCounter += 1

        if trialIndex + 1 < Self.trialsPerAxis {
            trialIndex += 1
            beginTrial()
        } else if axis == .horizontal {
            axis = .vertical
            trialIndex = 0
            beginTrial()
        } else {
            session.stimulus = .idle
            if block == .far {
                stage = .blockDone
            } else {
                finish()
            }
        }
    }

    // MARK: Finish

    func finish() {
        session.stimulus = .idle
        let samples = session.isRecording ? session.endRecording() : []
        let metrics = DissociatedAlignmentAnalysis.metrics(trials)
        if let run = EyeLabRunFactory.make(testId: DissociatedAlignmentTest.testId, session: session,
                                           geometry: appliedGeometry, metrics: metrics, samples: samples) {
            let result = EyeLabRunFactory.save(run, recorder: recorder)
            savedRun = result.run
            saveError = result.error
        }
        stage = .results
    }

    private func fail(_ message: String) {
        if session.isRecording { session.endRecording() }
        session.stimulus = .idle
        stage = .failed(message)
    }
}

// MARK: - View

struct DissociatedAlignmentTestView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var runner: DissociatedAlignmentRunner
    @State private var csvURL: URL?

    private let session: FaceTrackingSession
    private let palette: AnaglyphPalette

    init(context: EyeLabTestContext) {
        self.session = context.session
        self.palette = context.anaglyphPalette
        _runner = State(initialValue: DissociatedAlignmentRunner(session: context.session, recorder: context.recorder))
    }

    private var isImmersive: Bool { runner.stage == .trial }

    var body: some View {
        Group {
            switch runner.stage {
            case .intro: intro
            case .positioning: positioning
            case .trial: trial
            case .blockDone: blockDone
            case .results:
                DissociatedAlignmentResultsView(trials: runner.trials, csvURL: csvURL, saveError: runner.saveError) {
                    runner.showPositioning(.far)
                } onDone: {
                    dismiss()
                }
            case .failed(let message):
                EyeLabFailedView(message: message) { runner.showIntro() }
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.test.alignment.title", comment: "Dissociated alignment test title"))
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
                Text(NSLocalizedString("eyeLab.align.intro.body", comment: "What the alignment test does"))
                VStack(alignment: .leading, spacing: 10) {
                    EyeLabStepRow(number: 1, text: NSLocalizedString("eyeLab.align.intro.step1", comment: "Step 1"))
                    EyeLabStepRow(number: 2, text: NSLocalizedString("eyeLab.align.intro.step2", comment: "Step 2"))
                    EyeLabStepRow(number: 3, text: NSLocalizedString("eyeLab.align.intro.step3", comment: "Step 3"))
                    EyeLabStepRow(number: 4, text: NSLocalizedString("eyeLab.align.intro.step4", comment: "Step 4"))
                }
                colourCheck
                if let error = session.errorMessage {
                    Text(error).foregroundStyle(.orange).font(.callout)
                }
                Button {
                    runner.showPositioning(.far)
                } label: {
                    Text(NSLocalizedString("eyeLab.sensor.intro.continue", comment: "Continue to positioning"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                DisclaimerFooter().frame(maxWidth: .infinity)
            }
            .padding()
        }
    }

    /// Lets the user check each eye sees only its own colour.
    private var colourCheck: some View {
        GroupBox {
            HStack(spacing: 24) {
                VStack(spacing: 6) {
                    Rectangle().fill(palette.left).frame(width: 3, height: 44)
                    Text(NSLocalizedString("eyeLab.align.check.line", comment: "Line: left eye")).font(.caption)
                }
                VStack(spacing: 6) {
                    Circle().fill(palette.right).frame(width: 14, height: 14).frame(height: 44)
                    Text(NSLocalizedString("eyeLab.align.check.dot", comment: "Dot: right eye")).font(.caption)
                }
                Spacer()
            }
            .padding(8)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
            Text(NSLocalizedString("eyeLab.align.check.body", comment: "Close each eye to check the colours"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } label: {
            Text(NSLocalizedString("eyeLab.align.check.title", comment: "Glasses check title"))
        }
    }

    // MARK: Positioning

    private var positioning: some View {
        let status = runner.limits.evaluate(session.latestSample)
        let instructions = runner.block == .far
            ? NSLocalizedString("eyeLab.align.position.far", comment: "Hold the phone at 40 cm")
            : NSLocalizedString("eyeLab.align.position.near", comment: "Hold the phone at 25 cm")
        return VStack(spacing: 24) {
            Spacer()
            Image(systemName: "eyeglasses")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(instructions).multilineTextAlignment(.center)
            PositionReadout(sample: session.latestSample, limits: runner.limits)
            Text(EyeLabText.guardMessage(status))
                .font(.headline)
                .foregroundStyle(status == .ok ? .green : .orange)
            Spacer()
            Button {
                runner.startBlock()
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

    // MARK: Trial

    private var trial: some View {
        ZStack {
            Color.black

            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                let local = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                let dot = runner.dotPosition
                ZStack {
                    if runner.axis == .horizontal {
                        Rectangle()
                            .fill(palette.left)
                            .frame(width: 3, height: proxy.size.height * 0.7)
                            .position(local)
                    } else {
                        Rectangle()
                            .fill(palette.left)
                            .frame(width: proxy.size.width * 0.8, height: 3)
                            .position(local)
                    }
                    Circle()
                        .fill(palette.right)
                        .frame(width: 12, height: 12)
                        .position(x: CGFloat(dot.x) - frame.minX, y: CGFloat(dot.y) - frame.minY)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { runner.dragChanged(translation: $0.translation) }
                        .onEnded { _ in runner.dragEnded() },
                    including: runner.isInputFrozen ? .none : .all)
                .onAppear { updateCanvas(frame) }
                .onChange(of: frame) { updateCanvas(frame) }
            }
            .accessibilityHidden(true)

            VStack {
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
                    Text(trialLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.gray)
                }
                Spacer()
                controls
                DisclaimerFooter().opacity(0.4)
            }
            .padding()
            .padding(.vertical, 24)
        }
        .ignoresSafeArea()
        .distanceTiltGuard(runner.limits, session: session, isViolated: $runner.guardViolated)
    }

    private func updateCanvas(_ frame: CGRect) {
        runner.canvasCenter = Point2(x: Double(frame.midX), y: Double(frame.midY))
        runner.canvasHalfWidth = Double(frame.width / 2)
        runner.canvasHalfHeight = Double(frame.height / 2)
    }

    private var trialLabel: String {
        let axisName = runner.axis == .horizontal
            ? NSLocalizedString("eyeLab.align.axis.horizontal", comment: "Horizontal phase")
            : NSLocalizedString("eyeLab.align.axis.vertical", comment: "Vertical phase")
        return String(format: NSLocalizedString("eyeLab.align.trialLabel", comment: "%1$@ phase, %2$d trial, %3$d total, %4$.0f cm block"),
                      axisName, runner.trialIndex + 1, DissociatedAlignmentRunner.trialsPerAxis,
                      runner.block.targetDistanceCm)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Text(runner.axis == .horizontal
                 ? NSLocalizedString("eyeLab.align.instruction.horizontal", comment: "Drag the dot onto the vertical line")
                 : NSLocalizedString("eyeLab.align.instruction.vertical", comment: "Drag the dot onto the horizontal line"))
                .font(.caption)
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
            HStack(spacing: 20) {
                nudgeButton(runner.axis == .horizontal ? "arrow.left" : "arrow.down", steps: -1,
                            label: runner.axis == .horizontal
                                ? NSLocalizedString("eyeLab.align.nudge.left", comment: "Move dot left")
                                : NSLocalizedString("eyeLab.align.nudge.down", comment: "Move dot down"))
                Button {
                    runner.confirm()
                } label: {
                    Text(NSLocalizedString("eyeLab.align.confirm", comment: "Dot is centred"))
                        .frame(minWidth: 120)
                }
                .buttonStyle(.bordered)
                .tint(.gray)
                .disabled(!runner.canConfirm)
                nudgeButton(runner.axis == .horizontal ? "arrow.right" : "arrow.up", steps: 1,
                            label: runner.axis == .horizontal
                                ? NSLocalizedString("eyeLab.align.nudge.right", comment: "Move dot right")
                                : NSLocalizedString("eyeLab.align.nudge.up", comment: "Move dot up"))
            }
            if runner.isInputFrozen {
                Label(NSLocalizedString("eyeLab.align.frozen", comment: "Input frozen until position is OK"),
                      systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func nudgeButton(_ icon: String, steps: Double, label: String) -> some View {
        Button {
            runner.nudge(steps)
        } label: {
            Image(systemName: icon)
                .font(.title2)
                .frame(width: 48, height: 48)
        }
        .buttonStyle(.bordered)
        .tint(.gray)
        .buttonRepeatBehavior(.enabled)
        .disabled(runner.isInputFrozen)
        .accessibilityLabel(label)
    }

    // MARK: Block done

    private var blockDone: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: 56))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(NSLocalizedString("eyeLab.align.blockDone.title", comment: "40 cm block finished"))
                .font(.title3.bold())
            Text(NSLocalizedString("eyeLab.align.blockDone.body", comment: "Offer the optional near block"))
                .multilineTextAlignment(.center)
            Spacer()
            Button {
                runner.showPositioning(.near)
            } label: {
                Text(NSLocalizedString("eyeLab.align.blockDone.near", comment: "Add 25 cm block"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            Button {
                runner.finish()
            } label: {
                Text(NSLocalizedString("eyeLab.align.blockDone.finish", comment: "Finish and show results"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            DisclaimerFooter()
        }
        .padding()
    }
}

// MARK: - Results

struct DissociatedAlignmentResultsView: View {
    let trials: [AlignmentTrial]
    let csvURL: URL?
    let saveError: String?
    let onRunAgain: () -> Void
    let onDone: () -> Void

    var body: some View {
        List {
            Section {
                EyeLabResultCaveat()
                Text(NSLocalizedString("eyeLab.align.result.explain", comment: "How to read the prism values"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            ForEach([AlignmentBlock.far, .near], id: \.self) { block in
                let summaries = DissociatedAlignmentAnalysis.summaries(trials).filter { $0.block == block }
                if !summaries.isEmpty {
                    Section {
                        ForEach(summaries, id: \.axis) { s in
                            summaryRow(s)
                        }
                        ForEach(trials.filter { $0.block == block }) { t in
                            trialRow(t)
                        }
                    } header: {
                        Text(String(format: NSLocalizedString("eyeLab.align.result.block", comment: "Block header, %.0f cm"),
                                    block.targetDistanceCm))
                    }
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

    private func summaryRow(_ s: AlignmentAxisSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(s.axis == .horizontal
                     ? NSLocalizedString("eyeLab.align.result.horizontal", comment: "Horizontal (eso/exo)")
                     : NSLocalizedString("eyeLab.align.result.vertical", comment: "Vertical (hyper)"))
                    .font(.headline)
                Spacer()
                Text(valueText(mean: s.meanDiopters, sd: s.sdDiopters))
                    .font(.headline.monospacedDigit())
            }
            Text(directionText(s))
                .font(.callout)
                .foregroundStyle(.secondary)
            if let roll = s.meanRollDeg {
                Text(String(format: NSLocalizedString("eyeLab.align.result.roll", comment: "Mean head roll during trials, %.1f°"), roll))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let raw = s.meanRawDiopters {
                Text(String(format: NSLocalizedString("eyeLab.align.result.raw", comment: "Mean before roll correction, %+.1f Δ"), raw))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func trialRow(_ t: AlignmentTrial) -> some View {
        let axis = t.axis == .horizontal ? "H" : "V"
        return HStack {
            Text("\(axis)\(t.index + 1)").font(.caption.monospaced())
            Spacer()
            Text(t.signedDiopters.map { String(format: "%+.1f Δ", $0) } ?? "–")
                .font(.caption.monospacedDigit())
            if t.rollUsedDeg != nil, let raw = t.rawSignedDiopters {
                Text(String(format: NSLocalizedString("eyeLab.align.result.trialRaw", comment: "Uncorrected trial value, %+.1f Δ"), raw))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(String(format: "%.1f cm", t.distanceCmAtConfirm))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(String(format: NSLocalizedString("eyeLab.align.result.trialRoll", comment: "Roll during trial: mean ± SD"),
                        t.rollMeanDeg ?? t.rollAtConfirmDeg, t.rollSDDeg ?? 0))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func valueText(mean: Double?, sd: Double?) -> String {
        guard let mean else { return "–" }
        guard let sd else { return String(format: "%+.1f Δ", mean) }
        return String(format: "%+.1f ± %.1f Δ", mean, sd)
    }

    private func directionText(_ s: AlignmentAxisSummary) -> String {
        if s.axis == .horizontal {
            switch s.horizontalDeviation {
            case .eso: return NSLocalizedString("eyeLab.align.result.eso", comment: "Eso direction")
            case .exo: return NSLocalizedString("eyeLab.align.result.exo", comment: "Exo direction")
            default: return NSLocalizedString("eyeLab.align.result.neutral", comment: "Within ±0.5 Δ")
            }
        }
        switch s.hyperEye {
        case .right: return NSLocalizedString("eyeLab.align.result.rightHyper", comment: "Right hyper")
        case .left: return NSLocalizedString("eyeLab.align.result.leftHyper", comment: "Left hyper")
        case nil: return NSLocalizedString("eyeLab.align.result.neutral", comment: "Within ±0.5 Δ")
        }
    }
}
