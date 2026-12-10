// LiveSensorView.swift
// Visual Snow Solace
//
// Debug / sanity-check screen: shows the live projected gaze points and
// raw tracking values so the user can see whether tracking works at all
// (and whether the horizontal axis needs flipping) before running a test.

import SwiftUI

struct LiveSensorView: View {
    @Environment(AppSettings.self) private var settings
    private let session = FaceTrackingSession.shared

    var body: some View {
        @Bindable var settings = settings

        ZStack {
            Color(white: 0.08).ignoresSafeArea()

            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin
                ZStack {
                    if let s = session.latestSample {
                        dot(s.gazeLeft, color: .blue, size: 14, origin: origin)
                        dot(s.gazeRight, color: .red, size: 14, origin: origin)
                        dot(s.gazeCombined, color: .white, size: 22, origin: origin)
                        dot(s.gazeCorrected, color: .green, size: 22, origin: origin)
                    }
                }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)

            VStack(spacing: 8) {
                stats
                Spacer()
                legend
                Toggle(NSLocalizedString("eyeLab.live.flip", comment: "Flip horizontal gaze toggle"),
                       isOn: $settings.eyeLabFlipHorizontal)
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                DisclaimerFooter()
            }
            .padding()
        }
        .navigationTitle(NSLocalizedString("eyeLab.live.title", comment: "Live sensor view title"))
        .navigationBarTitleDisplayMode(.inline)
        .eyeLabTracking(session)
    }

    private func dot(_ p: Point2?, color: Color, size: CGFloat, origin: CGPoint) -> some View {
        Group {
            if let p {
                Circle()
                    .stroke(color, lineWidth: 3)
                    .frame(width: size, height: size)
                    .position(x: CGFloat(p.x) - origin.x, y: CGFloat(p.y) - origin.y)
            }
        }
    }

    private var stats: some View {
        let s = session.latestSample
        let tracked = s.map { $0.faceDetected && $0.isTracked } ?? false
        return VStack(alignment: .leading, spacing: 4) {
            if let error = session.errorMessage {
                Text(error).foregroundStyle(.orange)
            }
            statLine(NSLocalizedString("eyeLab.live.tracking", comment: "Tracking state label"),
                     tracked ? NSLocalizedString("eyeLab.live.tracked", comment: "Tracked")
                             : NSLocalizedString("eyeLab.live.notTracked", comment: "Not tracked"))
            if let s, tracked {
                statLine(NSLocalizedString("eyeLab.readout.distance", comment: "Distance readout label"),
                         String(format: "%.1f cm", s.distanceCm))
                statLine(NSLocalizedString("eyeLab.live.head", comment: "Head yaw/pitch/roll label"),
                         String(format: "%.1f° / %.1f° / %.1f°", s.headYawDeg, s.headPitchDeg, s.headRollDeg))
                statLine(NSLocalizedString("eyeLab.live.rollSmoothed", comment: "Smoothed head roll label"),
                         s.smoothedHeadRollDeg.map { String(format: "%.1f°", $0) } ?? "–")
                statLine(NSLocalizedString("eyeLab.live.eyes", comment: "Eye yaw/pitch label"),
                         String(format: "L %.1f°/%.1f°  R %.1f°/%.1f°",
                                s.leftEyeYawDeg, s.leftEyePitchDeg, s.rightEyeYawDeg, s.rightEyePitchDeg))
                statLine(NSLocalizedString("eyeLab.live.vergence", comment: "Vergence label"),
                         s.vergenceDeg.map { String(format: "%.2f°", $0) } ?? "–")
                statLine(NSLocalizedString("eyeLab.live.blink", comment: "Blink values label"),
                         String(format: "%.2f / %.2f", s.blinkLeft, s.blinkRight))
            }
            statLine(NSLocalizedString("eyeLab.live.rate", comment: "Sample rate label"),
                     String(format: "%.0f / %.0f Hz", session.effectiveSampleRate, session.nominalFrameRate))
            statLine(NSLocalizedString("eyeLab.live.dropped", comment: "Dropped frames label"),
                     "\(session.droppedFrameCount)")
            if let g = session.geometry {
                statLine(NSLocalizedString("eyeLab.live.screenKey", comment: "Screen key label"), g.screenKey)
                statLine(NSLocalizedString("eyeLab.live.mounting", comment: "Camera mounting rotation label"),
                         session.isRedetectingMounting
                            ? NSLocalizedString("eyeLab.live.mounting.detecting", comment: "Rotation being re-detected")
                            : EyeLabText.mountingRotation(g.cameraMountingRotationDeg))
                statLine(NSLocalizedString("eyeLab.live.camera", comment: "Camera position label"),
                         String(format: "%@ · %.0f, %.0f pt",
                                EyeLabText.cameraPositionSource(g.cameraPositionSource ?? .fallback),
                                g.cameraPositionPt.x, g.cameraPositionPt.y))
                statLine(NSLocalizedString("eyeLab.live.scale", comment: "Physical scale label"),
                         String(format: "%.2f pt/mm · %@", g.pointsPerMeter / 1000, EyeLabText.scaleSource(g.scaleSource)))
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func statLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.white.opacity(0.7))
            Spacer()
            Text(value)
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            legendItem(.blue, NSLocalizedString("eyeLab.live.legend.left", comment: "Legend left eye"))
            legendItem(.red, NSLocalizedString("eyeLab.live.legend.right", comment: "Legend right eye"))
            legendItem(.white, NSLocalizedString("eyeLab.live.legend.combined", comment: "Legend combined gaze"))
            legendItem(.green, NSLocalizedString("eyeLab.live.legend.corrected", comment: "Legend corrected gaze"))
        }
        .font(.caption2)
        .foregroundStyle(.white)
    }

    private func legendItem(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().stroke(color, lineWidth: 2).frame(width: 10, height: 10)
            Text(text)
        }
    }
}
