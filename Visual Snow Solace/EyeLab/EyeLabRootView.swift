// EyeLabRootView.swift
// Visual Snow Solace
//
// Entry point of the experimental Eye Lab. Gates access behind a one-time
// consent / disclaimer sheet (stored in AppStorage) and an ARKit face
// tracking capability check, then shows the Eye Lab menu: setup tools,
// registered tests, the session's gaze correction and run history.

import SwiftUI

enum EyeLabConsent {
    static let storageKey = "eyeLab.consentAccepted"
}

struct EyeLabRootView: View {
    @AppStorage(EyeLabConsent.storageKey) private var consentAccepted = false
    @State private var showConsent = false

    var body: some View {
        Group {
            if !FaceTrackingSession.isSupported {
                EyeLabUnsupportedView()
            } else if consentAccepted {
                EyeLabMenuView()
            } else {
                consentRequired
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.title", comment: "Eye Lab navigation title"))
        .onAppear {
            if FaceTrackingSession.isSupported && !consentAccepted { showConsent = true }
        }
        .sheet(isPresented: $showConsent) {
            EyeLabConsentSheet(isReview: false) {
                consentAccepted = true
                showConsent = false
            } onDecline: {
                showConsent = false
            }
            .interactiveDismissDisabled()
        }
    }

    private var consentRequired: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "hand.raised")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(NSLocalizedString("eyeLab.consent.required", comment: "Consent needed before using Eye Lab"))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(NSLocalizedString("eyeLab.consent.review", comment: "Button to review the Eye Lab consent")) {
                showConsent = true
            }
            .buttonStyle(.borderedProminent)
            Spacer()
            DisclaimerFooter()
        }
        .padding()
    }
}

// MARK: - Consent sheet

struct EyeLabConsentSheet: View {
    /// True when re-opened from the menu (no decline button, just Close).
    let isReview: Bool
    let onAccept: () -> Void
    var onDecline: () -> Void = {}

    private struct ConsentPoint: Hashable {
        let icon: String
        let key: String
    }

    private var points: [ConsentPoint] {
        [ConsentPoint(icon: "flask", key: "eyeLab.consent.point.experimental"),
         ConsentPoint(icon: "stethoscope", key: "eyeLab.consent.point.notDiagnostic"),
         ConsentPoint(icon: "questionmark.circle", key: "eyeLab.consent.point.noDetection"),
         ConsentPoint(icon: "lock.iphone", key: "eyeLab.consent.point.onDevice"),
         ConsentPoint(icon: "eye", key: "eyeLab.consent.point.professional")]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Spacer()
                        Image(systemName: "eye.trianglebadge.exclamationmark")
                            .font(.system(size: 48))
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Spacer()
                    }
                    Text(NSLocalizedString("eyeLab.consent.title", comment: "Consent sheet title"))
                        .font(.title.bold())
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)

                    ForEach(points, id: \.key) { point in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: point.icon)
                                .font(.title3)
                                .foregroundStyle(.blue)
                                .frame(width: 28)
                                .accessibilityHidden(true)
                            Text(NSLocalizedString(point.key, comment: "Consent point"))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    VStack(spacing: 12) {
                        Button {
                            onAccept()
                        } label: {
                            Text(NSLocalizedString(isReview ? "eyeLab.consent.close" : "eyeLab.consent.accept",
                                                   comment: "Consent primary button"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        if !isReview {
                            Button(NSLocalizedString("eyeLab.consent.decline", comment: "Consent decline button")) {
                                onDecline()
                            }
                            .controlSize(.large)
                        }
                    }
                    .padding(.top, 8)

                    DisclaimerFooter()
                        .frame(maxWidth: .infinity)
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Unsupported device

struct EyeLabUnsupportedView: View {
    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "faceid")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(NSLocalizedString("eyeLab.unsupported.title", comment: "Unsupported device title"))
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text(NSLocalizedString("eyeLab.unsupported.body", comment: "Unsupported device explanation"))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            DisclaimerFooter()
        }
        .padding()
    }
}

// MARK: - Menu

struct EyeLabMenuView: View {
    @Environment(AppSettings.self) private var settings
    @State private var showAbout = false

    private let session = FaceTrackingSession.shared
    private let recorder = EyeLabRecorder.shared

    private var context: EyeLabTestContext {
        EyeLabTestContext(session: session, recorder: recorder, anaglyphPalette: settings.anaglyphPalette)
    }

    var body: some View {
        let geometry = ScreenGeometryReader.current(setup: settings.eyeLabScreenSetup)

        List {
            Section {
                Label {
                    Text(NSLocalizedString("eyeLab.menu.banner", comment: "Experimental banner at top of Eye Lab menu"))
                        .font(.callout)
                } icon: {
                    Image(systemName: "flask").foregroundStyle(.orange)
                }
            }

            Section {
                NavigationLink(destination: ScreenSetupView()) {
                    row(icon: "rotate.right",
                        title: NSLocalizedString("eyeLab.menu.screenSetup", comment: "Screen setup row"),
                        detail: geometry.map(EyeLabText.screenSetupSummary) ?? "–",
                        warn: geometry.map { ScreenSetupStatus($0).needsAttention } ?? false)
                }
                NavigationLink(destination: PhysicalScaleCalibrationView()) {
                    row(icon: "creditcard",
                        title: NSLocalizedString("eyeLab.menu.scale", comment: "Physical scale calibration row"),
                        detail: geometry.map { EyeLabText.scaleSource($0.scaleSource) } ?? "–",
                        warn: geometry?.scaleSource == .estimated)
                }
                NavigationLink(destination: LiveSensorView()) {
                    row(icon: "dot.viewfinder",
                        title: NSLocalizedString("eyeLab.menu.live", comment: "Live sensor view row"),
                        detail: NSLocalizedString("eyeLab.menu.live.detail", comment: "Live sensor view row detail"))
                }
            } header: {
                Text(NSLocalizedString("eyeLab.menu.section.setup", comment: "Setup section header"))
            }

            Section {
                ForEach(EyeLabTestRegistry.tests, id: \.id) { test in
                    NavigationLink {
                        test.makeView(context: context)
                    } label: {
                        testRow(test)
                    }
                }
            } header: {
                Text(NSLocalizedString("eyeLab.menu.section.tests", comment: "Tests section header"))
            }

            Section {
                if session.correction != nil {
                    Label(NSLocalizedString("eyeLab.menu.correction.active", comment: "Gaze correction active"),
                          systemImage: "checkmark.seal")
                    Button(NSLocalizedString("eyeLab.menu.correction.clear", comment: "Clear gaze correction"), role: .destructive) {
                        session.correction = nil
                    }
                } else {
                    Label(NSLocalizedString("eyeLab.menu.correction.none", comment: "No gaze correction yet"),
                          systemImage: "seal")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(NSLocalizedString("eyeLab.menu.section.correction", comment: "Gaze correction section header"))
            } footer: {
                Text(NSLocalizedString("eyeLab.menu.correction.footer", comment: "Gaze correction explanation"))
            }

            Section {
                NavigationLink(destination: EyeLabRunsView()) {
                    row(icon: "clock.arrow.circlepath",
                        title: NSLocalizedString("eyeLab.menu.runs", comment: "Run history row"),
                        detail: String(format: NSLocalizedString("eyeLab.menu.runs.count", comment: "Number of saved runs, %d"),
                                       recorder.runs.count))
                }
                Button {
                    showAbout = true
                } label: {
                    Label(NSLocalizedString("eyeLab.menu.about", comment: "Show Eye Lab disclaimer again"),
                          systemImage: "info.circle")
                }
            } header: {
                Text(NSLocalizedString("eyeLab.menu.section.data", comment: "Data and info section header"))
            }

            Section {
                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .onAppear { recorder.reload() }
        .sheet(isPresented: $showAbout) {
            EyeLabConsentSheet(isReview: true) { showAbout = false }
        }
    }

    private func row(icon: String, title: String, detail: String, warn: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.blue)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(warn ? .orange : .secondary)
            }
        }
    }

    private func testRow(_ test: any EyeLabTest) -> some View {
        HStack(spacing: 12) {
            Image(systemName: test.systemImage)
                .font(.title3)
                .foregroundStyle(.blue)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(test.title)
                Text(test.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                HStack(spacing: 8) {
                    if let cm = test.targetDistanceCm {
                        requirementTag(icon: "ruler", text: String(format: "%.0f cm", cm))
                    }
                    if test.requiredSetup.contains(.anaglyph) {
                        requirementTag(icon: "eyeglasses",
                                       text: NSLocalizedString("eyeLab.requirement.anaglyph", comment: "Needs anaglyph glasses"))
                    }
                    if test.requiredSetup.contains(.physicalScale) {
                        requirementTag(icon: "creditcard",
                                       text: NSLocalizedString("eyeLab.requirement.scale", comment: "Needs physical scale"))
                    }
                    if test.requiredSetup.contains(.gazeCorrection) {
                        requirementTag(icon: "scope",
                                       text: NSLocalizedString("eyeLab.requirement.correction", comment: "Needs gaze correction"))
                    }
                }
            }
        }
    }

    private func requirementTag(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }
}
