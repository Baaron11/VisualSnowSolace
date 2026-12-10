// PhysicalScaleCalibrationView.swift
// Visual Snow Solace
//
// Lets the user calibrate the screen's physical scale by matching two
// on-screen lines to a physical reference held against the display:
//
// - Axis: across the width (short axis) or along the height (long axis).
//   Defaults to the height when the card's short side cannot fit across
//   the width at the estimated scale (e.g. a foldable's narrow outer screen).
// - Reference: the ID-1 card's short side (53.98 mm), its long side
//   (85.60 mm, only offered if it fits) or a ruler at 20/30/40/50 mm.
//
// The marker runs edge to edge with no margins. The slider covers ±40 %
// around the estimated length, with fine ±0.1 pt buttons that repeat when
// held. The result is stored per screen size (points per mm) in
// AppSettings together with the axis / reference used, so a foldable keeps
// one value per display. Nothing is photographed or scanned.

import SwiftUI

struct PhysicalScaleCalibrationView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var axis: ScaleCalibrationAxis = .width
    @State private var reference: ScaleCalibrationReference = .cardShortSide
    @State private var rulerMM: Double = 30
    /// Scale being adjusted, points per millimetre. The on-screen length of
    /// the reference is derived from it, so switching axis or reference
    /// keeps the scale.
    @State private var pointsPerMM: Double = 0

    @State private var screenKey = ""
    @State private var source: PhysicalScaleSource = .estimated
    @State private var estimatedPointsPerMM: Double = 6
    @State private var portraitWidthPt: Double = 0
    @State private var portraitHeightPt: Double = 0
    @State private var orientation: ScreenOrientation = .portrait
    @State private var didLoad = false

    private var referenceMM: Double { ScaleCalibrationMath.referenceMM(reference, rulerMM: rulerMM) }
    private var axisLengthPt: Double { axis == .width ? portraitWidthPt : portraitHeightPt }
    private var lengthRange: ClosedRange<Double> {
        ScaleCalibrationMath.lengthRange(referenceMM: referenceMM, estimatedPointsPerMM: estimatedPointsPerMM,
                                         axisLengthPt: max(axisLengthPt, 1))
    }
    /// On-screen length of the reference, points.
    private var lengthPt: Double { pointsPerMM * referenceMM }
    private var availableReferences: [ScaleCalibrationReference] {
        ScaleCalibrationMath.availableReferences(axisLengthPt: axisLengthPt, estimatedPointsPerMM: estimatedPointsPerMM)
    }
    /// The chosen axis runs horizontally in the current window.
    private var axisIsHorizontal: Bool { (axis == .width) != orientation.isLandscape }

    var body: some View {
        ZStack {
            // Shaded band between the lines (behind the controls).
            GeometryReader { proxy in
                band(size: proxy.size)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)

            VStack {
                Spacer(minLength: 0)
                controls
            }

            // The lines themselves stay visible on top of everything.
            GeometryReader { proxy in
                lines(size: proxy.size)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(NSLocalizedString("eyeLab.scale.card.accessibility", comment: "Card outline accessibility"))
        }
        .navigationTitle(NSLocalizedString("eyeLab.scale.title", comment: "Card calibration title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { load(force: false) }
        .onChange(of: axis) { _, _ in referenceChanged() }
        .onChange(of: reference) { _, _ in referenceChanged() }
        .onChange(of: rulerMM) { _, _ in referenceChanged() }
    }

    // MARK: Marker

    /// Start / end of the reference along the axis, centred, in view points.
    private func markerSpan(size: CGSize) -> (start: CGFloat, end: CGFloat) {
        let extent = axisIsHorizontal ? size.width : size.height
        let length = CGFloat(min(lengthPt, Double(extent)))
        return ((extent - length) / 2, (extent + length) / 2)
    }

    private func band(size: CGSize) -> some View {
        let span = markerSpan(size: size)
        return Path { p in
            if axisIsHorizontal {
                p.addRect(CGRect(x: span.start, y: 0, width: span.end - span.start, height: size.height))
            } else {
                p.addRect(CGRect(x: 0, y: span.start, width: size.width, height: span.end - span.start))
            }
        }
        .fill(Color.accentColor.opacity(0.10))
    }

    private func lines(size: CGSize) -> some View {
        let span = markerSpan(size: size)
        return ZStack {
            Path { p in
                for v in [span.start, span.end] {
                    if axisIsHorizontal {
                        p.move(to: CGPoint(x: v, y: 0))
                        p.addLine(to: CGPoint(x: v, y: size.height))
                    } else {
                        p.move(to: CGPoint(x: 0, y: v))
                        p.addLine(to: CGPoint(x: size.width, y: v))
                    }
                }
            }
            .stroke(Color.accentColor, lineWidth: 1)

            Text(String(format: "%.2f mm", referenceMM))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .rotationEffect(axisIsHorizontal ? .zero : .degrees(-90))
                .position(x: axisIsHorizontal ? size.width / 2 : 28,
                          y: axisIsHorizontal ? size.height * 0.25 : size.height / 2)
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 10) {
            Text(instructions)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker(NSLocalizedString("eyeLab.scale.axis", comment: "Calibration axis picker"), selection: $axis) {
                ForEach(ScaleCalibrationAxis.allCases, id: \.self) { a in
                    Text(EyeLabText.scaleAxis(a)).tag(a)
                }
            }
            .pickerStyle(.segmented)

            Picker(NSLocalizedString("eyeLab.scale.reference", comment: "Calibration reference picker"), selection: $reference) {
                ForEach(availableReferences, id: \.self) { r in
                    Text(EyeLabText.scaleReference(r)).tag(r)
                }
            }
            .pickerStyle(.segmented)

            if reference == .ruler {
                Picker(NSLocalizedString("eyeLab.scale.rulerLength", comment: "Ruler length picker"), selection: $rulerMM) {
                    ForEach(ScaleCalibrationMath.rulerLengthsMM, id: \.self) { mm in
                        Text(String(format: "%.0f mm", mm)).tag(mm)
                    }
                }
                .pickerStyle(.segmented)
            }

            HStack(spacing: 8) {
                fineButton(-ScaleCalibrationMath.fineStepPt, icon: "minus.circle",
                           label: NSLocalizedString("eyeLab.scale.smaller", comment: "Make rectangle smaller"))
                Slider(value: sliderBinding, in: lengthRange)
                    .accessibilityLabel(NSLocalizedString("eyeLab.scale.slider", comment: "Rectangle size slider"))
                fineButton(ScaleCalibrationMath.fineStepPt, icon: "plus.circle",
                           label: NSLocalizedString("eyeLab.scale.larger", comment: "Make rectangle larger"))
            }

            Text(String(format: NSLocalizedString("eyeLab.scale.status", comment: "Current scale status: %1$@ source, %2$.2f points per mm, %3$@ screen key"),
                        EyeLabText.scaleSource(source), pointsPerMM, screenKey))
                .font(.caption.monospacedDigit())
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
                    settings.setEyeLabPointsPerMM(pointsPerMM,
                                                  calibration: ScaleCalibrationInfo(axis: axis, reference: reference,
                                                                                    referenceMM: referenceMM),
                                                  forScreenKey: screenKey)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(screenKey.isEmpty || pointsPerMM <= 0)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }

    private var instructions: String {
        switch reference {
        case .cardShortSide, .cardLongSide:
            return String(format: NSLocalizedString("eyeLab.scale.instructions.card",
                                                    comment: "Card calibration instructions, %@ = which side"),
                          EyeLabText.scaleReference(reference))
        case .ruler:
            return String(format: NSLocalizedString("eyeLab.scale.instructions.ruler",
                                                    comment: "Ruler calibration instructions, %.0f = length in mm"),
                          rulerMM)
        }
    }

    private var sliderBinding: Binding<Double> {
        Binding {
            min(max(lengthPt, lengthRange.lowerBound), lengthRange.upperBound)
        } set: { newValue in
            setLength(newValue)
        }
    }

    private func fineButton(_ step: Double, icon: String, label: String) -> some View {
        Button {
            setLength(lengthPt + step)
        } label: {
            Image(systemName: icon).font(.title2)
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    // MARK: State

    /// Sets the on-screen length (clamped to the slider range) and with it the scale.
    private func setLength(_ length: Double) {
        let clamped = min(max(length, lengthRange.lowerBound), lengthRange.upperBound)
        pointsPerMM = ScaleCalibrationMath.pointsPerMM(lengthPt: clamped, referenceMM: referenceMM) ?? estimatedPointsPerMM
    }

    /// Keeps the current scale when the axis or reference changes (clamped
    /// to the new range), and falls back to the short side if the long side
    /// no longer fits.
    private func referenceChanged() {
        if !availableReferences.contains(reference) {
            reference = .cardShortSide
        }
        if pointsPerMM <= 0 { pointsPerMM = estimatedPointsPerMM }
        setLength(lengthPt)
    }

    /// Starts from the best current estimate for this screen.
    private func load(force: Bool) {
        guard force || !didLoad else { return }
        didLoad = true
        guard let geometry = ScreenGeometryReader.current(setup: settings.eyeLabScreenSetup) else { return }
        screenKey = geometry.screenKey
        source = geometry.scaleSource
        orientation = geometry.orientation
        portraitWidthPt = geometry.orientation.isLandscape ? geometry.heightPt : geometry.widthPt
        portraitHeightPt = geometry.orientation.isLandscape ? geometry.widthPt : geometry.heightPt
        estimatedPointsPerMM = geometry.pointsPerMeter / 1000

        if let info = settings.eyeLabScaleCalibrationByScreen[screenKey], geometry.scaleSource == .userCalibrated {
            axis = info.axis
            reference = info.reference
            if info.reference == .ruler { rulerMM = info.referenceMM }
        } else {
            axis = ScaleCalibrationMath.defaultAxis(portraitWidthPt: portraitWidthPt,
                                                    estimatedPointsPerMM: estimatedPointsPerMM)
            reference = .cardShortSide
        }
        if !availableReferences.contains(reference) { reference = .cardShortSide }
        pointsPerMM = estimatedPointsPerMM
        setLength(lengthPt)
    }
}
