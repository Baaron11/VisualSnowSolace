// AnaglyphCalibrationView.swift
// Visual Snow Solace
//
// Step-by-step anaglyph glasses calibration. The user picks a preset and lens
// orientation, then tunes each eye's color until it vanishes through the
// opposite lens (crosstalk / "ghost" cancellation), and finally verifies the
// result with overlapping shapes. Edits are held in a draft and only saved
// to AppSettings when verification succeeds.

import SwiftUI

struct AnaglyphCalibrationView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    private enum Step: Int {
        case setup, leftColor, rightColor, verify, done
    }

    private let totalSteps = 4

    @State private var config = AnaglyphConfig.defaults
    @State private var step: Step = .setup
    /// 0 = asking about the left eye, 1 = asking about the right eye.
    @State private var verifyPhase = 0
    @State private var loaded = false

    var body: some View {
        ZStack {
            config.background.color.ignoresSafeArea()

            VStack(spacing: 16) {
                if step != .done {
                    Text(String(format: NSLocalizedString("anaglyphCal.stepProgress", comment: "Step progress, e.g. Step 1 of 4"),
                                step.rawValue + 1, totalSteps))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }

                ScrollView {
                    VStack(spacing: 20) {
                        switch step {
                        case .setup: setupStep
                        case .leftColor: colorStep(isLeft: true)
                        case .rightColor: colorStep(isLeft: false)
                        case .verify: verifyStep
                        case .done: doneStep
                        }
                    }
                    .padding(.horizontal)
                }

                navigationButtons
            }
            .padding(.vertical)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .navigationTitle(NSLocalizedString("anaglyphCal.title", comment: "Calibration screen title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(NSLocalizedString("anaglyphCal.reset", comment: "Reset to defaults button")) {
                    settings.resetAnaglyphDefaults()
                    config = .defaults
                    verifyPhase = 0
                    step = .setup
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            config = settings.anaglyphConfig
            loaded = true
        }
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

            VStack(alignment: .leading, spacing: 6) {
                Text(NSLocalizedString("anaglyphCal.setup.background", comment: "Background picker label"))
                    .font(.subheadline)
                Picker(NSLocalizedString("anaglyphCal.setup.background", comment: "Background picker label"),
                       selection: $config.background) {
                    ForEach(AnaglyphBackground.allCases) { bg in
                        Text(bg.localizedName).tag(bg)
                    }
                }
                .pickerStyle(.segmented)
                Text(NSLocalizedString("anaglyphCal.setup.background.note", comment: "Why a dimmer background helps"))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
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

            RoundedRectangle(cornerRadius: 16)
                .fill(binding.wrappedValue.color)
                .frame(height: 220)
                .accessibilityLabel(NSLocalizedString("anaglyphCal.patch.accessibility", comment: "Color patch accessibility"))

            AnaglyphColorAdjuster(color: binding)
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
                        finish()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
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
                .foregroundStyle(.white.opacity(0.8))
        }
        .padding(.top, 40)
    }

    // MARK: - Shared

    /// Left-eye circle overlapping a right-eye square.
    private var shapesPreview: some View {
        ZStack {
            Rectangle()
                .fill(config.rightEyeColor.color)
                .frame(width: 130, height: 130)
                .offset(x: 35)
            Circle()
                .fill(config.leftEyeColor.color)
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

// MARK: - Color adjuster

/// Hue + brightness sliders with an RGB fine-tune disclosure group. HSB values
/// are kept locally so hue survives when brightness passes through zero.
private struct AnaglyphColorAdjuster: View {
    @Binding var color: StoredColor
    @State private var hue: Double
    @State private var saturation: Double
    @State private var brightness: Double

    init(color: Binding<StoredColor>) {
        _color = color
        let hsb = color.wrappedValue.hsb
        _hue = State(initialValue: hsb.h)
        _saturation = State(initialValue: hsb.s)
        _brightness = State(initialValue: hsb.b)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            sliderRow(NSLocalizedString("anaglyphCal.hue", comment: "Hue slider"),
                      value: Binding(get: { hue }, set: { hue = $0; commitHSB() }))
            sliderRow(NSLocalizedString("anaglyphCal.brightness", comment: "Brightness slider"),
                      value: Binding(get: { brightness }, set: { brightness = $0; commitHSB() }))

            DisclosureGroup(NSLocalizedString("anaglyphCal.fineTune", comment: "Fine-tune RGB disclosure")) {
                VStack(spacing: 8) {
                    sliderRow(NSLocalizedString("anaglyphCal.red", comment: "Red slider"),
                              value: Binding(get: { color.r }, set: { color.r = $0; syncHSB() }))
                    sliderRow(NSLocalizedString("anaglyphCal.green", comment: "Green slider"),
                              value: Binding(get: { color.g }, set: { color.g = $0; syncHSB() }))
                    sliderRow(NSLocalizedString("anaglyphCal.blue", comment: "Blue slider"),
                              value: Binding(get: { color.b }, set: { color.b = $0; syncHSB() }))
                }
                .padding(.top, 8)
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline)
            Slider(value: value, in: 0...1)
                .accessibilityLabel(title)
        }
    }

    private func commitHSB() {
        color = StoredColor(hue: hue, saturation: saturation, brightness: brightness)
    }

    private func syncHSB() {
        let hsb = color.hsb
        // Keep the last hue when it is undefined (gray / black).
        if hsb.s > 0.001 && hsb.b > 0.001 { hue = hsb.h }
        saturation = hsb.s
        brightness = hsb.b
    }
}
