// PhysicalScaleCalibrationView.swift
// Visual Snow Solace
//
// Lets the user calibrate the screen's physical scale by resizing an
// on-screen rectangle until it matches a standard ID-1 card (credit / bank /
// library card, 85.60 × 53.98 mm) held against the display. The result is
// stored per screen size in AppSettings, so a foldable keeps one value per
// display. Nothing is photographed or scanned.

import SwiftUI

struct PhysicalScaleCalibrationView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    /// Width on screen, in points, of the card's SHORT side (53.98 mm). The
    /// card is shown upright so the measured edge fits across a portrait
    /// phone; its long side may run off the bottom, which does not matter.
    @State private var cardWidthPt: Double = 0
    @State private var screenKey = ""
    @State private var source: PhysicalScaleSource = .estimated
    @State private var didLoad = false

    /// Card long side / short side.
    private var aspect: Double { PhysicalScale.cardWidthMM / PhysicalScale.cardHeightMM }

    var body: some View {
        GeometryReader { proxy in
            let maxWidth = max(101, Double(proxy.size.width) - 24)
            let width = min(cardWidthPt, maxWidth)
            let maxCardHeight = max(120, Double(proxy.size.height) - 300)
            let height = min(width * aspect, maxCardHeight)
            let pointsPerMM = width / PhysicalScale.cardHeightMM

            VStack(spacing: 16) {
                Text(NSLocalizedString("eyeLab.scale.instructions", comment: "Card calibration instructions"))
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                // ID-1 corner radius is 3.18 mm.
                UnevenRoundedRectangle(topLeadingRadius: CGFloat(3.18 * pointsPerMM),
                                       topTrailingRadius: CGFloat(3.18 * pointsPerMM))
                    .fill(Color.accentColor.opacity(0.10))
                    .overlay(alignment: .top) {
                        // Measured edge: thick line across the top.
                        Rectangle().fill(Color.accentColor).frame(height: 2)
                    }
                    .overlay {
                        HStack {
                            Rectangle().fill(Color.accentColor).frame(width: 2)
                            Spacer()
                            Rectangle().fill(Color.accentColor).frame(width: 2)
                        }
                    }
                    .overlay {
                        Text("53.98 mm")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: CGFloat(width), height: CGFloat(height))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .accessibilityLabel(NSLocalizedString("eyeLab.scale.card.accessibility", comment: "Card outline accessibility"))

                HStack {
                    Button {
                        cardWidthPt = max(100, cardWidthPt - 0.5)
                    } label: {
                        Image(systemName: "minus.circle").font(.title2)
                    }
                    .accessibilityLabel(NSLocalizedString("eyeLab.scale.smaller", comment: "Make rectangle smaller"))

                    Slider(value: $cardWidthPt, in: 100...maxWidth, step: 0.5)
                        .accessibilityLabel(NSLocalizedString("eyeLab.scale.slider", comment: "Rectangle size slider"))

                    Button {
                        cardWidthPt = min(maxWidth, cardWidthPt + 0.5)
                    } label: {
                        Image(systemName: "plus.circle").font(.title2)
                    }
                    .accessibilityLabel(NSLocalizedString("eyeLab.scale.larger", comment: "Make rectangle larger"))
                }
                .padding(.horizontal)

                Text(String(format: NSLocalizedString("eyeLab.scale.status", comment: "Current scale status: %1$@ source, %2$.2f points per mm, %3$@ screen key"),
                            EyeLabText.scaleSource(source), pointsPerMM, screenKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                HStack {
                    Button(NSLocalizedString("eyeLab.scale.reset", comment: "Remove card calibration"), role: .destructive) {
                        settings.setEyeLabPointsPerMM(nil, forScreenKey: screenKey)
                        load(force: true)
                    }
                    .disabled(settings.eyeLabPointsPerMM(forScreenKey: screenKey) == nil)

                    Spacer()

                    Button(NSLocalizedString("eyeLab.scale.save", comment: "Save card calibration")) {
                        settings.setEyeLabPointsPerMM(pointsPerMM, forScreenKey: screenKey)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(screenKey.isEmpty)
                }
                .padding(.horizontal)

                DisclaimerFooter()
                    .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .navigationTitle(NSLocalizedString("eyeLab.scale.title", comment: "Card calibration title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { load(force: false) }
    }

    /// Starts from the best current estimate for this screen.
    private func load(force: Bool) {
        guard force || !didLoad else { return }
        didLoad = true
        guard let geometry = ScreenGeometryReader.current(calibrations: settings.eyeLabPointsPerMMByScreen) else { return }
        screenKey = geometry.screenKey
        source = geometry.scaleSource
        cardWidthPt = geometry.pointsPerMeter / 1000 * PhysicalScale.cardHeightMM
    }
}
