// DistanceTiltGuard.swift
// Visual Snow Solace
//
// Reusable view modifiers for Eye Lab screens:
// - `.eyeLabTracking()` starts face tracking while the view is visible and
//   keeps the session in sync with AppSettings.
// - `.distanceTiltGuard(...)` dims the content and shows live guidance when
//   the viewing distance or head roll leaves the allowed range, and reports
//   the (debounced) violation so a test can pause.

import SwiftUI

// MARK: - Tracking lifecycle

private struct EyeLabTrackingModifier: ViewModifier {
    @Environment(AppSettings.self) private var settings
    let session: FaceTrackingSession

    func body(content: Content) -> some View {
        content
            .onAppear {
                sync()
                session.start()
            }
            .onDisappear { session.stop() }
            .onChange(of: settings.eyeLabScreenSetup) { sync() }
            .onChange(of: settings.eyeLabFlipHorizontal) { sync() }
            .alert(NSLocalizedString("eyeLab.mounting.prompt.title", comment: "Camera rotated prompt title"),
                   isPresented: isPromptPresented) {
                Button(NSLocalizedString("eyeLab.mounting.prompt.fix", comment: "Fix the camera rotation automatically")) {
                    if let suggestion = session.mountingSuggestion {
                        settings.setEyeLabMountingRotation(suggestion.degrees, forScreenKey: suggestion.screenKey)
                    }
                    session.clearMountingSuggestion()
                }
                Button(NSLocalizedString("eyeLab.mounting.prompt.notNow", comment: "Dismiss the camera rotation prompt"),
                       role: .cancel) {
                    session.clearMountingSuggestion()
                }
            } message: {
                Text(String(format: NSLocalizedString("eyeLab.mounting.prompt.message",
                                                      comment: "Camera rotated prompt body, %d = detected rotation in degrees"),
                            session.mountingSuggestion?.degrees ?? 0))
            }
    }

    /// Only automatic suggestions prompt; Screen setup handles manual ones.
    private var isPromptPresented: Binding<Bool> {
        Binding {
            guard let s = session.mountingSuggestion else { return false }
            return !s.isManual
        } set: { presented in
            if !presented, session.mountingSuggestion?.isManual == false {
                session.clearMountingSuggestion()
            }
        }
    }

    private func sync() {
        session.screenSetup = settings.eyeLabScreenSetup
        session.flipHorizontal = settings.eyeLabFlipHorizontal
    }
}

extension View {
    /// Runs face tracking while this view is on screen.
    func eyeLabTracking(_ session: FaceTrackingSession = .shared) -> some View {
        modifier(EyeLabTrackingModifier(session: session))
    }
}

// MARK: - Distance / tilt guard

struct DistanceTiltGuard: ViewModifier {
    let session: FaceTrackingSession
    let limits: DistanceTiltLimits
    var isEnabled: Bool = true
    @Binding var isViolated: Bool

    @State private var debouncer = GuardDebouncer()
    @State private var evaluator: GuardEvaluator?

    func body(content: Content) -> some View {
        let status = currentStatus
        let showWarning = isEnabled && debouncer.isViolated

        content
            .opacity(showWarning ? 0.2 : 1)
            .animation(.easeInOut(duration: 0.2), value: showWarning)
            .overlay {
                if showWarning {
                    GuardWarningView(status: status, sample: session.latestSample, limits: limits)
                        .transition(.opacity)
                }
            }
            .onChange(of: session.latestSample?.frameTimestamp) {
                let t = session.latestSample?.frameTimestamp ?? 0
                var e = evaluator ?? GuardEvaluator(limits: limits)
                if e.limits != limits { e.reset(limits: limits) }
                let newStatus = e.update(session.latestSample)
                evaluator = e
                debouncer.update(status: newStatus, at: t)
                let violated = isEnabled && debouncer.isViolated
                if violated != isViolated { isViolated = violated }
            }
            .onChange(of: session.isRunning) {
                if !session.isRunning, isEnabled, !isViolated { isViolated = true }
            }
    }

    /// Latest status with the roll hysteresis applied.
    private var currentStatus: GuardStatus {
        guard let e = evaluator, e.limits == limits else { return limits.evaluate(session.latestSample) }
        return e.status
    }
}

extension View {
    /// Dims and overlays guidance when distance or roll leave `limits`.
    /// Roll is the smoothed roll with hysteresis (DistanceTiltLimits);
    /// `isViolated` is then debounced (≈0.3 s to trip, 0.5 s to clear).
    func distanceTiltGuard(_ limits: DistanceTiltLimits,
                           session: FaceTrackingSession = .shared,
                           isEnabled: Bool = true,
                           isViolated: Binding<Bool> = .constant(false)) -> some View {
        modifier(DistanceTiltGuard(session: session, limits: limits, isEnabled: isEnabled, isViolated: isViolated))
    }
}

// MARK: - Warning overlay

private struct GuardWarningView: View {
    let status: GuardStatus
    let sample: EyeSample?
    let limits: DistanceTiltLimits

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            Text(EyeLabText.guardMessage(status))
                .font(.headline)
                .multilineTextAlignment(.center)
            PositionReadout(sample: sample, limits: limits)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding()
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch status {
        case .ok: return "checkmark.circle"
        case .noFace: return "face.dashed"
        case .tooClose, .tooFar: return "arrow.up.and.down"
        case .tilted: return "level"
        }
    }
}

/// Live distance + roll with in-range colouring. Reused by tests.
struct PositionReadout: View {
    let sample: EyeSample?
    let limits: DistanceTiltLimits

    var body: some View {
        let tracked = sample.map { $0.faceDetected && $0.isTracked } ?? false
        let distance = sample?.distanceCm ?? 0
        // Smoothed roll (the value the guards use); raw roll stays in the data.
        let roll = sample?.guardRollDeg ?? 0
        let distanceOK = tracked && distance >= limits.minCm && distance <= limits.maxCm
        let rollOK = tracked && abs(roll) <= limits.maxRollDeg

        HStack(spacing: 24) {
            readout(title: NSLocalizedString("eyeLab.readout.distance", comment: "Distance readout label"),
                    value: tracked ? String(format: "%.0f cm", distance) : "–",
                    target: String(format: "%.0f–%.0f cm", limits.minCm, limits.maxCm),
                    ok: distanceOK)
            readout(title: NSLocalizedString("eyeLab.readout.roll", comment: "Head roll readout label"),
                    value: tracked ? String(format: "%.1f°", roll) : "–",
                    target: String(format: "< %.0f°", limits.maxRollDeg),
                    ok: rollOK)
        }
    }

    private func readout(title: String, value: String, target: String, ok: Bool) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.title2.monospacedDigit().bold())
                .foregroundStyle(ok ? .green : .orange)
            Text(target).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
