// ScreenSetupView.swift
// Visual Snow Solace
//
// "Screen setup" in the Eye Lab menu: per-screen values the geometry model
// cannot read from the system, keyed by screen size so a foldable keeps
// one set per display.
//
// - Camera rotation: some displays (e.g. a foldable's inner screen) have
//   the face-tracking camera physically rotated relative to the display's
//   "up". Picked manually (0/90/180/270°) or re-detected from the head roll.
//   Only quarter turns are ever stored, so a real habitual head tilt is
//   still measured rather than zeroed out.
// - Camera location: the user drags a crosshair to the point of the display
//   closest to the front camera. Used ahead of the built-in device table.
// - Scale: link to the physical-scale calibration.
//
// Also defines ScreenSetupBanner, shown on test intros when the current
// screen has no stored rotation or uses the camera-position fallback.

import SwiftUI

struct ScreenSetupView: View {
    @Environment(AppSettings.self) private var settings
    private let session = FaceTrackingSession.shared

    @State private var detectedMessage: String?

    var body: some View {
        let geometry = ScreenGeometryReader.current(setup: settings.eyeLabScreenSetup)

        List {
            if let geometry {
                screenSection(geometry)
                rotationSection(geometry)
                cameraSection(geometry)
                scaleSection(geometry)
            } else {
                Text("–")
            }

            Section {
                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.setup.title", comment: "Screen setup title"))
        .navigationBarTitleDisplayMode(.inline)
        .eyeLabTracking(session)
        .onDisappear { session.cancelMountingRedetect() }
        .onChange(of: session.mountingSuggestion) { storeManualDetection() }
    }

    // MARK: Screen

    private func screenSection(_ g: ScreenGeometry) -> some View {
        Section {
            LabeledContent(NSLocalizedString("eyeLab.setup.screenKey", comment: "Screen key label"), value: g.screenKey)
            LabeledContent(NSLocalizedString("eyeLab.runs.detail.screen", comment: "Screen label"),
                           value: EyeLabText.foldState(g.foldStateGuess))
        } header: {
            Text(NSLocalizedString("eyeLab.setup.section.screen", comment: "Current screen section header"))
        } footer: {
            Text(NSLocalizedString("eyeLab.setup.screen.footer", comment: "Values are stored per screen"))
        }
    }

    // MARK: Rotation

    private func rotationSection(_ g: ScreenGeometry) -> some View {
        let key = g.screenKey
        let stored = settings.eyeLabMountingRotation(forScreenKey: key)
        let selection = Binding<Int> {
            stored ?? -1
        } set: { newValue in
            settings.setEyeLabMountingRotation(newValue, forScreenKey: key)
            detectedMessage = nil
        }

        return Section {
            Picker(NSLocalizedString("eyeLab.setup.rotation.picker", comment: "Camera rotation picker"),
                   selection: selection) {
                ForEach(CameraMounting.allowedDegrees, id: \.self) { deg in
                    Text("\(deg)°").tag(deg)
                }
            }
            .pickerStyle(.segmented)

            LabeledContent(NSLocalizedString("eyeLab.setup.rotation.current", comment: "Stored rotation label"),
                           value: EyeLabText.mountingRotation(stored))
            if let roll = session.latestSample.flatMap({ $0.faceDetected && $0.isTracked ? $0.guardRollDeg : nil }) {
                LabeledContent(NSLocalizedString("eyeLab.setup.rotation.roll", comment: "Live head roll label"),
                               value: String(format: "%.1f°", roll))
                    .monospacedDigit()
            }

            if session.isRedetectingMounting {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(NSLocalizedString("eyeLab.setup.rotation.detecting", comment: "Detecting: hold your head level"))
                        .font(.callout)
                }
            } else {
                Button {
                    detectedMessage = nil
                    session.redetectMounting()
                } label: {
                    Label(NSLocalizedString("eyeLab.setup.rotation.redetect", comment: "Re-detect camera rotation"),
                          systemImage: "arrow.triangle.2.circlepath.camera")
                }
            }
            if let detectedMessage {
                Text(detectedMessage).font(.callout).foregroundStyle(.green)
            }
            if session.mountingDetectionFailed && !session.isRedetectingMounting {
                Text(NSLocalizedString("eyeLab.setup.rotation.failed", comment: "Could not detect the rotation"))
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text(NSLocalizedString("eyeLab.setup.section.rotation", comment: "Camera rotation section header"))
        } footer: {
            Text(NSLocalizedString("eyeLab.setup.rotation.footer", comment: "What the camera rotation is"))
        }
    }

    /// A manual re-detect finished: store it (snapped, possibly 0°).
    private func storeManualDetection() {
        guard let s = session.mountingSuggestion, s.isManual else { return }
        settings.setEyeLabMountingRotation(s.degrees, forScreenKey: s.screenKey)
        detectedMessage = String(format: NSLocalizedString("eyeLab.setup.rotation.detected",
                                                           comment: "Detected and saved rotation, %d degrees"), s.degrees)
        session.clearMountingSuggestion()
    }

    // MARK: Camera location

    private func cameraSection(_ g: ScreenGeometry) -> some View {
        let key = g.screenKey
        let source = g.cameraPositionSource ?? .fallback
        return Section {
            LabeledContent(NSLocalizedString("eyeLab.setup.camera.source", comment: "Camera position source label"),
                           value: EyeLabText.cameraPositionSource(source))
                .foregroundStyle(source == .fallback ? .orange : .primary)
            LabeledContent(NSLocalizedString("eyeLab.setup.camera.position", comment: "Camera position label"),
                           value: String(format: "x %.0f · y %.0f pt", g.cameraPositionPt.x, g.cameraPositionPt.y))
                .monospacedDigit()
            NavigationLink(destination: CameraLocationView()) {
                Label(NSLocalizedString("eyeLab.setup.camera.edit", comment: "Set camera location"),
                      systemImage: "scope")
            }
            if settings.eyeLabCameraPosition(forScreenKey: key) != nil {
                Button(NSLocalizedString("eyeLab.setup.camera.reset", comment: "Remove user camera location"), role: .destructive) {
                    settings.setEyeLabCameraPosition(nil, forScreenKey: key)
                }
            }
        } header: {
            Text(NSLocalizedString("eyeLab.setup.section.camera", comment: "Camera location section header"))
        } footer: {
            Text(NSLocalizedString("eyeLab.setup.camera.footer", comment: "Why the camera location matters"))
        }
    }

    // MARK: Scale

    private func scaleSection(_ g: ScreenGeometry) -> some View {
        Section {
            NavigationLink(destination: PhysicalScaleCalibrationView()) {
                LabeledContent(NSLocalizedString("eyeLab.menu.scale", comment: "Physical scale calibration row"),
                               value: EyeLabText.scaleSource(g.scaleSource))
            }
            if let info = settings.eyeLabScaleCalibrationByScreen[g.screenKey], g.scaleSource == .userCalibrated {
                Text(EyeLabText.scaleCalibration(info))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Camera location

/// Full-screen crosshair the user drags to the point of the display closest
/// to the front camera. Stored per screen in portrait window points.
struct CameraLocationView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    /// Crosshair in window points (current orientation).
    @State private var point = Point2(x: 0, y: 0)
    @State private var dragStart: Point2?
    @State private var geometry: ScreenGeometry?

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let local = CGPoint(x: CGFloat(point.x) - frame.minX, y: CGFloat(point.y) - frame.minY)
            ZStack {
                Color(white: 0.08)

                // Full-length guide lines make the crosshair easy to see near
                // an edge, where a finger would hide it.
                Path { p in
                    p.move(to: CGPoint(x: local.x, y: 0))
                    p.addLine(to: CGPoint(x: local.x, y: proxy.size.height))
                    p.move(to: CGPoint(x: 0, y: local.y))
                    p.addLine(to: CGPoint(x: proxy.size.width, y: local.y))
                }
                .stroke(Color.yellow.opacity(0.6), lineWidth: 1)

                Circle()
                    .stroke(Color.yellow, lineWidth: 2)
                    .frame(width: 28, height: 28)
                    .position(local)
                Circle()
                    .fill(Color.yellow)
                    .frame(width: 4, height: 4)
                    .position(local)

                controls
                    .frame(maxWidth: 360)
                    .padding()
            }
            .contentShape(Rectangle())
            // Relative drag anywhere on screen, so the finger never covers the crosshair.
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? point
                        if dragStart == nil { dragStart = start }
                        setPoint(Point2(x: start.x + Double(value.translation.width),
                                        y: start.y + Double(value.translation.height)))
                    }
                    .onEnded { _ in dragStart = nil })
        }
        .ignoresSafeArea()
        .eyeLabImmersive(true)
        .onAppear(perform: load)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Text(NSLocalizedString("eyeLab.setup.camera.instructions", comment: "Drag the crosshair to the camera"))
                .font(.callout)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                nudge("arrow.left", dx: -1, dy: 0)
                nudge("arrow.up", dx: 0, dy: -1)
                nudge("arrow.down", dx: 0, dy: 1)
                nudge("arrow.right", dx: 1, dy: 0)
            }
            Text(String(format: "x %.0f · y %.0f pt", point.x, point.y))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            HStack {
                Button(NSLocalizedString("eyeLab.setup.camera.cancel", comment: "Cancel camera location")) {
                    dismiss()
                }
                Spacer()
                Button(NSLocalizedString("eyeLab.setup.camera.save", comment: "Save camera location")) {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .disabled(geometry == nil)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .environment(\.colorScheme, .dark)
    }

    private func nudge(_ icon: String, dx: Double, dy: Double) -> some View {
        Button {
            setPoint(Point2(x: point.x + dx, y: point.y + dy))
        } label: {
            Image(systemName: icon).frame(width: 36, height: 30)
        }
        .buttonStyle(.bordered)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(NSLocalizedString("eyeLab.setup.camera.nudge", comment: "Move crosshair one point"))
    }

    private func setPoint(_ p: Point2) {
        guard let g = geometry else {
            point = p
            return
        }
        point = Point2(x: min(max(p.x, 0), g.widthPt), y: min(max(p.y, 0), g.heightPt))
    }

    private func load() {
        geometry = ScreenGeometryReader.current(setup: settings.eyeLabScreenSetup)
        if let g = geometry { setPoint(g.cameraPositionPt) }
    }

    private func save() {
        guard let g = geometry else { return }
        let portraitWidth = g.orientation.isLandscape ? g.heightPt : g.widthPt
        let portraitHeight = g.orientation.isLandscape ? g.widthPt : g.heightPt
        let portrait = DeviceDisplayTable.unrotate(point, from: g.orientation,
                                                   portraitWidth: portraitWidth, portraitHeight: portraitHeight)
        settings.setEyeLabCameraPosition(portrait, forScreenKey: g.screenKey)
        dismiss()
    }
}

// MARK: - Banner

/// Shown on test intros when the current screen has no stored camera
/// rotation or uses the camera-position fallback. Points to Screen setup;
/// never blocks the test.
struct ScreenSetupBanner: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let geometry = ScreenGeometryReader.current(setup: settings.eyeLabScreenSetup) {
            let status = ScreenSetupStatus(geometry)
            if status.needsAttention {
                NavigationLink(destination: ScreenSetupView()) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "rotate.right")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(NSLocalizedString("eyeLab.setup.banner.title", comment: "Screen setup banner title"))
                                .font(.callout.bold())
                            if status.mountingMissing {
                                Text(NSLocalizedString("eyeLab.setup.banner.rotation", comment: "No camera rotation stored"))
                                    .font(.caption)
                            }
                            if status.cameraFallback {
                                Text(NSLocalizedString("eyeLab.setup.banner.camera", comment: "Camera location unknown"))
                                    .font(.caption)
                            }
                            Text(NSLocalizedString("eyeLab.setup.banner.open", comment: "Open Screen setup"))
                                .font(.caption.bold())
                                .foregroundStyle(Color.accentColor)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.primary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
