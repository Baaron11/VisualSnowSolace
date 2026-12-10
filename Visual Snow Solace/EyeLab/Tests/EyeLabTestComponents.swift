// EyeLabTestComponents.swift
// Visual Snow Solace
//
// Small pieces shared by the Eye Lab test screens: the "uncalibrated, not
// diagnostic" caveat, numbered instruction steps, the failure screen, a
// labelled metric row and a helper that builds an EyeLabRun with the
// current device / screen metadata.

import SwiftUI

/// Caveat shown on every experimental result screen.
struct EyeLabResultCaveat: View {
    var body: some View {
        Label {
            Text(NSLocalizedString("eyeLab.caveat.uncalibrated", comment: "Results are uncalibrated and not diagnostic"))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Numbered instruction step.
struct EyeLabStepRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.callout.bold())
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Full-screen error with a retry button.
struct EyeLabFailedView: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message).multilineTextAlignment(.center)
            Button(NSLocalizedString("eyeLab.sensor.retry", comment: "Try again"), action: onRetry)
                .buttonStyle(.borderedProminent)
            Spacer()
            DisclaimerFooter()
        }
        .padding()
    }
}

/// "Name ……… value" row using the shared metric formatting.
struct EyeLabMetricRow: View {
    let title: String
    let value: Double?
    let unit: String
    var decimals: Int?

    var body: some View {
        LabeledContent(title) {
            if let value, value.isFinite {
                Text(formatted(value)).monospacedDigit()
            } else {
                Text("–")
            }
        }
    }

    private func formatted(_ v: Double) -> String {
        if let decimals {
            let n = String(format: "%.\(decimals)f", v)
            if unit.isEmpty { return n }
            return unit.hasPrefix("°") ? n + unit : "\(n) \(unit)"
        }
        return EyeLabText.metricValue(EyeLabMetric(key: "", value: v, unit: unit))
    }
}

/// Results section with the export link, save error and finish buttons.
struct EyeLabResultActions: View {
    let csvURL: URL?
    let saveError: String?
    let onRunAgain: () -> Void
    let onDone: () -> Void

    var body: some View {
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
    }
}

enum EyeLabRunFactory {
    /// Builds a run with the device / screen metadata of `session`.
    /// Returns nil when no screen geometry is known yet.
    static func make(testId: String, session: FaceTrackingSession,
                     geometry: ScreenGeometry? = nil,
                     metrics: [EyeLabMetric], verdict: String? = nil,
                     samples: [EyeSample]) -> EyeLabRun? {
        guard let geometry = geometry ?? session.geometry else { return nil }
        var run = EyeLabRun(id: UUID(), testId: testId, date: Date(),
                            deviceModel: ScreenGeometryReader.modelIdentifier,
                            systemVersion: ScreenGeometryReader.systemVersion,
                            foldStateGuess: geometry.foldStateGuess,
                            geometry: geometry, nominalFrameRate: session.nominalFrameRate,
                            appliedCorrection: session.correction, learnedCorrection: nil,
                            metrics: metrics, verdict: verdict, samples: samples)
        run.recordScreenSetup(geometry: geometry, setup: session.screenSetup)
        return run
    }

    /// Saves `run` and returns the stored run (with head-posture metrics)
    /// or the error message.
    static func save(_ run: EyeLabRun, recorder: EyeLabRecorder) -> (run: EyeLabRun, error: String?) {
        do {
            let saved = try recorder.save(run)
            return (saved, nil)
        } catch {
            return (run, error.localizedDescription)
        }
    }
}

extension View {
    /// Hides navigation chrome and keeps the screen awake while a test runs.
    func eyeLabImmersive(_ isImmersive: Bool) -> some View {
        self
            .toolbar(isImmersive ? .hidden : .automatic, for: .navigationBar)
            .toolbar(isImmersive ? .hidden : .automatic, for: .tabBar)
            .navigationBarBackButtonHidden(isImmersive)
            .statusBarHidden(isImmersive)
            .persistentSystemOverlays(isImmersive ? .hidden : .automatic)
    }
}
