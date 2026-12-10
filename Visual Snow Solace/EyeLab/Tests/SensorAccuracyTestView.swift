// SensorAccuracyTestView.swift
// Visual Snow Solace
//
// The Eye Lab viability gate. Guides the user to ~40 cm with the phone
// level, runs the 9-point grid (twice, randomised) and a 10 s fixation,
// then shows accuracy, precision, data loss, sample rate, fixation
// stability and the vergence noise floor in plain language.

import SwiftUI
import UIKit

struct SensorAccuracyTestView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var runner: SensorAccuracyRunner
    @State private var csvURL: URL?

    private let session: FaceTrackingSession

    init(context: EyeLabTestContext, limits: DistanceTiltLimits) {
        self.session = context.session
        _runner = State(initialValue: SensorAccuracyRunner(session: context.session,
                                                           recorder: context.recorder,
                                                           limits: limits))
    }

    private var isRunning: Bool { runner.stage == .running }

    var body: some View {
        Group {
            switch runner.stage {
            case .intro:
                intro
            case .positioning:
                positioning
            case .running:
                running
            case .analyzing:
                VStack(spacing: 16) {
                    ProgressView()
                    Text(NSLocalizedString("eyeLab.sensor.analyzing", comment: "Analyzing results"))
                    DisclaimerFooter()
                }
                .padding()
            case .results:
                if let report = runner.report {
                    SensorAccuracyResultsView(report: report, csvURL: csvURL, saveError: runner.saveError) {
                        runner.showPositioning()
                    } onDone: {
                        dismiss()
                    }
                }
            case .failed(let message):
                failed(message)
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.test.sensorAccuracy.title", comment: "Sensor accuracy test title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isRunning ? .hidden : .automatic, for: .navigationBar)
        .toolbar(isRunning ? .hidden : .automatic, for: .tabBar)
        .navigationBarBackButtonHidden(isRunning)
        .statusBarHidden(isRunning)
        .persistentSystemOverlays(isRunning ? .hidden : .automatic)
        .eyeLabTracking(session)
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
        let geometry = ScreenGeometryReader.current(setup: settings.eyeLabScreenSetup)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenSetupBanner()
                Text(NSLocalizedString("eyeLab.sensor.intro.body", comment: "What the sensor accuracy test does"))

                VStack(alignment: .leading, spacing: 10) {
                    step(1, NSLocalizedString("eyeLab.sensor.intro.step1", comment: "Step 1"))
                    step(2, NSLocalizedString("eyeLab.sensor.intro.step2", comment: "Step 2"))
                    step(3, NSLocalizedString("eyeLab.sensor.intro.step3", comment: "Step 3"))
                    step(4, NSLocalizedString("eyeLab.sensor.intro.step4", comment: "Step 4"))
                }

                if let geometry {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(EyeLabText.scaleSource(geometry.scaleSource),
                                  systemImage: geometry.scaleSource == .estimated ? "exclamationmark.triangle" : "checkmark.circle")
                                .foregroundStyle(geometry.scaleSource == .estimated ? .orange : .green)
                            if geometry.scaleSource == .estimated {
                                Text(NSLocalizedString("eyeLab.sensor.intro.scaleWarning", comment: "Scale estimated warning"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            NavigationLink(destination: PhysicalScaleCalibrationView()) {
                                Text(NSLocalizedString("eyeLab.sensor.intro.calibrate", comment: "Open card calibration"))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text(NSLocalizedString("eyeLab.menu.scale", comment: "Physical scale calibration row"))
                    }
                }

                if let error = session.errorMessage {
                    Text(error).foregroundStyle(.orange).font(.callout)
                }

                Button {
                    runner.showPositioning()
                } label: {
                    Text(NSLocalizedString("eyeLab.sensor.intro.continue", comment: "Continue to positioning"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
            }
            .padding()
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.callout.bold())
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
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
            if let error = session.errorMessage {
                Text(error).foregroundStyle(.orange).font(.callout)
            }
            Spacer()
            Button {
                startRun()
            } label: {
                Text(NSLocalizedString("eyeLab.sensor.position.start", comment: "Start the test"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(status != .ok)

            Button(NSLocalizedString("eyeLab.sensor.position.back", comment: "Back to instructions")) {
                runner.backToIntro()
            }
            DisclaimerFooter()
        }
        .padding()
    }

    private func startRun() {
        guard let window = ScreenGeometryReader.currentWindow else { return }
        let bounds = window.bounds
        let insets = window.safeAreaInsets
        let points = SensorAccuracyLayout.gridPoints(
            x: Double(insets.left), y: Double(insets.top),
            width: Double(bounds.width - insets.left - insets.right),
            height: Double(bounds.height - insets.top - insets.bottom))
        runner.start(gridPoints: points, center: Point2(x: Double(bounds.midX), y: Double(bounds.midY)))
    }

    // MARK: Running

    private var running: some View {
        ZStack {
            Color(white: 0.12)

            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin
                if let target = runner.currentStimulus.target {
                    TargetMark()
                        .id("\(runner.currentStimulus.trialIndex ?? -1)-\(runner.currentStimulus.targetId ?? "")")
                        .transition(.scale(scale: 1.8).combined(with: .opacity))
                        .position(x: CGFloat(target.x) - origin.x, y: CGFloat(target.y) - origin.y)
                }
            }
            .animation(.easeOut(duration: 0.25), value: runner.currentStimulus.trialIndex)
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
                    ProgressView(value: runner.progress)
                        .tint(.white.opacity(0.5))
                        .frame(width: 100)
                }
                Spacer()
                if runner.currentStimulus.phase == .fixation || runner.currentStimulus.targetId == SensorAccuracyLayout.fixationTargetId {
                    Text(NSLocalizedString("eyeLab.sensor.running.fixation", comment: "Keep looking at the centre dot"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
                DisclaimerFooter()
                    .opacity(0.4)
            }
            .padding()
        }
        .ignoresSafeArea()
        .distanceTiltGuard(runner.limits, session: session, isViolated: $runner.guardViolated)
    }

    // MARK: Failed

    private func failed(_ message: String) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message).multilineTextAlignment(.center)
            Button(NSLocalizedString("eyeLab.sensor.retry", comment: "Try again")) {
                runner.backToIntro()
            }
            .buttonStyle(.borderedProminent)
            Spacer()
            DisclaimerFooter()
        }
        .padding()
    }
}

// MARK: - Target

/// Bullseye fixation target: white ring with a small red centre.
private struct TargetMark: View {
    var body: some View {
        ZStack {
            Circle().stroke(.white, lineWidth: 3).frame(width: 28, height: 28)
            Circle().fill(.red).frame(width: 6, height: 6)
        }
    }
}

// MARK: - Results

struct SensorAccuracyResultsView: View {
    let report: SensorAccuracyReport
    let csvURL: URL?
    let saveError: String?
    let onRunAgain: () -> Void
    let onDone: () -> Void

    /// 1 prism dioptre = atan(1/100) ≈ 0.573°.
    private static let degreesPerPrismDiopter = EyeLabMath.degrees(atan(0.01))

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(EyeLabText.verdictTitle(report.verdict)).font(.title3.bold())
                    Text(summaryText)
                    Text(EyeLabText.verdictDetail(report.verdict))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section {
                metric("accuracy.combined", report.combined.accuracyDeg, "°")
                metric("accuracy.left", report.left.accuracyDeg, "°")
                metric("accuracy.right", report.right.accuracyDeg, "°")
                metric("precision.combined", report.combined.precisionRMSDeg, "°")
                metric("precision.left", report.left.precisionRMSDeg, "°")
                metric("precision.right", report.right.precisionRMSDeg, "°")
                metric("accuracy.corrected", report.correctedAccuracyDeg, "°")
                metric("accuracy.crossValidated", report.crossValidatedAccuracyDeg, "°")
            } header: {
                Text(NSLocalizedString("eyeLab.result.section.gaze", comment: "Gaze accuracy section"))
            } footer: {
                Text(NSLocalizedString("eyeLab.result.section.gaze.footer", comment: "Explains accuracy vs precision"))
            }

            Section {
                metric("lost", report.lostPercent, "%")
                metric("blink", report.blinkPercent, "%")
                metric("rate", report.effectiveHz, "Hz")
                metric("rate.nominal", report.nominalHz, "Hz")
                metric("dropped", Double(report.droppedFrames), "")
                metric("distance.mean", report.meanDistanceCm, "cm")
            } header: {
                Text(NSLocalizedString("eyeLab.result.section.tracking", comment: "Tracking quality section"))
            }

            Section {
                metric("fixation.bcea", report.fixation?.bceaDeg2, "°²")
                metric("fixation.sd", report.fixation?.sdCombinedDeg, "°")
                metric("vergence.mean", report.vergenceMeanDeg, "°")
                metric("vergence.sd", report.vergenceSDDeg, "°")
            } header: {
                Text(NSLocalizedString("eyeLab.result.section.fixation", comment: "Fixation section"))
            } footer: {
                Text(NSLocalizedString("eyeLab.result.section.fixation.footer", comment: "Explains vergence noise floor"))
            }

            Section {
                pointGrid
            } header: {
                Text(NSLocalizedString("eyeLab.result.section.points", comment: "Per-point section"))
            }

            Section {
                if let csvURL {
                    ShareLink(item: csvURL) {
                        Label(NSLocalizedString("eyeLab.export.csv", comment: "Export raw samples as CSV"),
                              systemImage: "tablecells")
                    }
                }
                if let saveError {
                    Text(saveError).foregroundStyle(.red).font(.caption)
                }
                Button(NSLocalizedString("eyeLab.result.runAgain", comment: "Run the test again"), action: onRunAgain)
                Button(NSLocalizedString("eyeLab.result.done", comment: "Finish"), action: onDone)
            } footer: {
                Text(NSLocalizedString("eyeLab.export.footer", comment: "Export privacy footer"))
            }

            Section {
                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var summaryText: String {
        guard let typical = report.typicalErrorDeg else {
            return NSLocalizedString("eyeLab.result.summary.none", comment: "No usable data")
        }
        let needed = max(typical, report.combined.precisionRMSDeg ?? 0)
        let rounded = (needed * 10).rounded(.up) / 10
        return String(format: NSLocalizedString("eyeLab.result.summary", comment: "Plain-language summary: %1$.1f typical error deg, %2$.1f threshold deg, %3$.1f threshold in prism dioptres"),
                      typical, rounded, rounded / Self.degreesPerPrismDiopter)
    }

    @ViewBuilder
    private func metric(_ key: String, _ value: Double?, _ unit: String) -> some View {
        LabeledContent(EyeLabText.metricName(key)) {
            if let value, value.isFinite {
                Text(EyeLabText.metricValue(EyeLabMetric(key: key, value: value, unit: unit)))
                    .monospacedDigit()
            } else {
                Text("–")
            }
        }
    }

    /// 3×3 mini map of per-point combined accuracy.
    private var pointGrid: some View {
        let byId = Dictionary(uniqueKeysWithValues: report.points.map { ($0.pointId, $0) })
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<SensorAccuracyLayout.gridSize, id: \.self) { row in
                GridRow {
                    ForEach(0..<SensorAccuracyLayout.gridSize, id: \.self) { col in
                        let id = SensorAccuracyLayout.pointId(row * SensorAccuracyLayout.gridSize + col)
                        let point = byId[id]
                        VStack(spacing: 2) {
                            Text(point?.combined.accuracyDeg.map { String(format: "%.1f°", $0) } ?? "–")
                                .font(.callout.monospacedDigit().bold())
                            Text(point?.combined.precisionRMSDeg.map { String(format: "±%.2f°", $0) } ?? "")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(color(for: point?.combined.accuracyDeg).opacity(0.2),
                                    in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func color(for accuracy: Double?) -> Color {
        guard let accuracy else { return .gray }
        if accuracy <= 1 { return .green }
        if accuracy <= 2 { return .yellow }
        return .red
    }
}
