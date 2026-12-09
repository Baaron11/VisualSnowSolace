// AnaglyphCalibrationView.swift
// Visual Snow Solace
//
// Step-by-step anaglyph glasses calibration. The user picks a preset and lens
// orientation, then tunes each eye's color until it vanishes through the
// opposite lens (crosstalk / "ghost" cancellation), and finally verifies the
// result with overlapping shapes, and finally balances per-eye brightness.
// The draft always starts from the user's saved configuration and is only
// written back to AppSettings when the last step is saved.

import SwiftUI

struct AnaglyphCalibrationView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    private enum Step: Int {
        case setup, leftColor, rightColor, verify, balance, done
    }

    private let totalSteps = 5

    @State private var config = AnaglyphConfig.defaults
    @State private var step: Step = .setup
    /// 0 = asking about the left eye, 1 = asking about the right eye.
    @State private var verifyPhase = 0
    @State private var loaded = false

    /// Text color that stays readable on whatever background the user picked.
    private var foreground: Color { config.background.isLight ? .black : .white }

    var body: some View {
        ZStack {
            config.background.color.ignoresSafeArea()

            VStack(spacing: 16) {
                if step != .done {
                    Text(String(format: NSLocalizedString("anaglyphCal.stepProgress", comment: "Step progress, e.g. Step 1 of 4"),
                                step.rawValue + 1, totalSteps))
                        .font(.caption)
                        .foregroundStyle(foreground.opacity(0.7))
                }

                ScrollView {
                    VStack(spacing: 20) {
                        switch step {
                        case .setup: setupStep
                        case .leftColor: colorStep(isLeft: true)
                        case .rightColor: colorStep(isLeft: false)
                        case .verify: verifyStep
                        case .balance: balanceStep
                        case .done: doneStep
                        }
                    }
                    .padding(.horizontal)
                }

                navigationButtons
            }
            .padding(.vertical)
        }
        .foregroundStyle(foreground)
        .preferredColorScheme(config.background.isLight ? .light : .dark)
        .navigationTitle(NSLocalizedString("anaglyphCal.title", comment: "Calibration screen title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(NSLocalizedString("anaglyphCal.startOver", comment: "Start over from preset")) {
                        startOver()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel(NSLocalizedString("anaglyphCal.menu.accessibility", comment: "More options"))
                }
            }
        }
        .onAppear {
            // Always begin from what the user has saved, never from defaults.
            guard !loaded else { return }
            config = settings.anaglyphConfig
            loaded = true
        }
    }

    /// Clean restart: keeps only the chosen preset (or red/green when custom).
    /// Saved settings are untouched until the final step is saved.
    private func startOver() {
        var fresh = AnaglyphConfig.defaults
        fresh.apply(preset: config.preset == .custom ? .redGreen : config.preset)
        config = fresh
        verifyPhase = 0
        step = .setup
    }

    // MARK: - Step 1: Setup

    private var setupStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(NSLocalizedString("anaglyphCal.setup.title", comment: "Setup step title"))
                .font(.title3.bold())

            Picker(NSLocalizedString("anaglyphCal.setup.preset", comment: "Preset picker label"),
                   selection: Binding(get: { config.preset }, set: { config.apply(preset: $0) })) {
                ForEach(AnaglyphPreset.allCases) { preset in
                    Text(preset.localizedName).tag(preset)
                }
            }
            .pickerStyle(.menu)

            VStack(alignment: .leading, spacing: 6) {
                Text(NSLocalizedString("anaglyphCal.setup.orientation", comment: "Lens orientation label"))
                    .font(.subheadline)
                Picker(NSLocalizedString("anaglyphCal.setup.orientation", comment: "Lens orientation label"),
                       selection: $config.lensSwap) {
                    Text(orientationLabel(left: config.leftColor, right: config.rightColor)).tag(false)
                    Text(orientationLabel(left: config.rightColor, right: config.leftColor)).tag(true)
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(NSLocalizedString("anaglyphCal.setup.background", comment: "Background picker label"))
                    .font(.subheadline)
                AnaglyphBackgroundPresets(color: $config.background)
                DisclosureGroup(NSLocalizedString("anaglyphBackground.custom", comment: "Custom background color")) {
                    AnaglyphColorEditor(color: $config.background, swatchHeight: 60)
                        .padding(.top, 8)
                }
                Text(NSLocalizedString("anaglyphCal.setup.background.note", comment: "Why a dimmer background helps"))
                    .font(.caption)
                    .foregroundStyle(foreground.opacity(0.7))
            }

            Text(NSLocalizedString("anaglyphCal.setup.preview", comment: "Preview label"))
                .font(.subheadline)
            shapesPreview
                .frame(maxWidth: .infinity)
        }
    }

    private func orientationLabel(left: StoredColor, right: StoredColor) -> String {
        String(format: NSLocalizedString("anaglyphCal.setup.orientationOption", comment: "Left eye color / right eye color option"),
               left.localizedName, right.localizedName)
    }

    // MARK: - Steps 2 & 3: Color adjustment

    private func colorStep(isLeft: Bool) -> some View {
        let binding = Binding<StoredColor>(
            get: { isLeft ? config.leftEyeColor : config.rightEyeColor },
            set: { if isLeft { config.leftEyeColor = $0 } else { config.rightEyeColor = $0 } }
        )
        let titleKey = isLeft ? "anaglyphCal.left.title" : "anaglyphCal.right.title"
        let instructionKey = isLeft ? "anaglyphCal.left.instruction" : "anaglyphCal.right.instruction"

        return VStack(alignment: .leading, spacing: 16) {
            Text(NSLocalizedString(titleKey, comment: "Color step title"))
                .font(.title3.bold())
            Text(NSLocalizedString(instructionKey, comment: "Color step instruction"))
                .font(.body)

            AnaglyphColorEditor(color: binding, swatchHeight: 200)
                .id(isLeft)
        }
    }

    // MARK: - Step 4: Verify

    private var verifyStep: some View {
        VStack(spacing: 16) {
            Text(NSLocalizedString("anaglyphCal.verify.title", comment: "Verify step title"))
                .font(.title3.bold())

            shapesPreview

            Text(NSLocalizedString(verifyPhase == 0 ? "anaglyphCal.verify.left" : "anaglyphCal.verify.right",
                                   comment: "Verification question"))
                .font(.body)
                .multilineTextAlignment(.center)

            HStack(spacing: 16) {
                Button(NSLocalizedString("anaglyphCal.no", comment: "No")) {
                    step = verifyPhase == 0 ? .leftColor : .rightColor
                    verifyPhase = 0
                }
                .buttonStyle(.bordered)

                Button(NSLocalizedString("anaglyphCal.yes", comment: "Yes")) {
                    if verifyPhase == 0 {
                        verifyPhase = 1
                    } else {
                        step = .balance
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
    }

    // MARK: - Step 5: Balance

    private var balanceStep: some View {
        let palette = AnaglyphPalette(config: config)
        return VStack(spacing: 16) {
            Text(NSLocalizedString("anaglyphCal.balance.title", comment: "Balance step title"))
                .font(.title3.bold())
            Text(NSLocalizedString("anaglyphCal.balance.instruction", comment: "Balance step instruction"))
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 24) {
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 12).fill(palette.left).frame(width: 120, height: 120)
                    Text(NSLocalizedString("anaglyphCal.balance.leftShape", comment: "Left-eye shape caption"))
                        .font(.caption)
                }
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 12).fill(palette.right).frame(width: 120, height: 120)
                    Text(NSLocalizedString("anaglyphCal.balance.rightShape", comment: "Right-eye shape caption"))
                        .font(.caption)
                }
            }
            .accessibilityHidden(true)

            AnaglyphBalanceControl(balance: $config.balance)
        }
    }

    private var doneStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .accessibilityHidden(true)
            Text(NSLocalizedString("anaglyphCal.done.title", comment: "Calibration saved title"))
                .font(.title3.bold())
            Text(NSLocalizedString("anaglyphCal.done.body", comment: "Calibration saved body"))
                .multilineTextAlignment(.center)
                .foregroundStyle(foreground.opacity(0.8))
        }
        .padding(.top, 40)
    }

    // MARK: - Shared

    /// Left-eye circle overlapping a right-eye square.
    private var shapesPreview: some View {
        let palette = AnaglyphPalette(config: config)
        return ZStack {
            Rectangle()
                .fill(palette.right)
                .frame(width: 130, height: 130)
                .offset(x: 35)
            Circle()
                .fill(palette.left)
                .frame(width: 130, height: 130)
                .offset(x: -35)
        }
        .frame(height: 150)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var navigationButtons: some View {
        HStack(spacing: 16) {
            switch step {
            case .setup:
                Button(NSLocalizedString("anaglyphCal.next", comment: "Next")) { step = .leftColor }
                    .buttonStyle(.borderedProminent)
            case .leftColor:
                Button(NSLocalizedString("anaglyphCal.back", comment: "Back")) { step = .setup }
                    .buttonStyle(.bordered)
                Button(NSLocalizedString("anaglyphCal.next", comment: "Next")) { step = .rightColor }
                    .buttonStyle(.borderedProminent)
            case .rightColor:
                Button(NSLocalizedString("anaglyphCal.back", comment: "Back")) { step = .leftColor }
                    .buttonStyle(.bordered)
                Button(NSLocalizedString("anaglyphCal.next", comment: "Next")) {
                    verifyPhase = 0
                    step = .verify
                }
                .buttonStyle(.borderedProminent)
            case .verify:
                Button(NSLocalizedString("anaglyphCal.back", comment: "Back")) { step = .rightColor }
                    .buttonStyle(.bordered)
            case .balance:
                Button(NSLocalizedString("anaglyphCal.back", comment: "Back")) {
                    verifyPhase = 0
                    step = .verify
                }
                .buttonStyle(.bordered)
                Button(NSLocalizedString("anaglyphCal.save", comment: "Save")) { finish() }
                    .buttonStyle(.borderedProminent)
            case .done:
                Button(NSLocalizedString("anaglyphCal.done", comment: "Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        .padding(.horizontal)
    }

    private func finish() {
        settings.applyAnaglyphConfig(config)
        settings.anaglyphCalibrated = true
        step = .done
    }
}
