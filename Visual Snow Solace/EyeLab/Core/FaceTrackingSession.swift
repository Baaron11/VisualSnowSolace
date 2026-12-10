// FaceTrackingSession.swift
// Visual Snow Solace
//
// @Observable wrapper around a plain ARSession running
// ARFaceTrackingConfiguration. No camera preview is shown; frames arrive
// through the ARSessionDelegate on the main queue, are copied into a
// RawFaceFrame (the ARFrame is never retained), and turned into EyeSamples.
//
// The session also carries the current stimulus state so each sample
// records where the target was, plus an optional affine correction learned
// by the sensor accuracy test, which stays active for the app session.

import ARKit
import Foundation
import Observation
import QuartzCore
import simd
import UIKit

@Observable
final class FaceTrackingSession: NSObject {

    /// One shared instance so the learned correction survives navigation
    /// for the rest of the app session.
    static let shared = FaceTrackingSession()

    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    // MARK: Live state

    private(set) var latestSample: EyeSample?
    private(set) var geometry: ScreenGeometry?
    private(set) var isRunning = false
    private(set) var errorMessage: String?
    private(set) var effectiveSampleRate: Double = 0
    private(set) var droppedFrameCount = 0
    private(set) var nominalFrameRate: Double = 60
    private(set) var recordedCount = 0

    // MARK: Configuration

    /// What is currently on screen; copied into every sample.
    var stimulus = StimulusState.idle
    /// Applied to produce EyeSample.gazeCorrected. Learned by the 9-point test.
    var correction: AffineCorrection?
    var flipHorizontal = false
    /// Per-screen setup (scale calibrations, camera mounting rotation,
    /// camera location), mirrored from AppSettings.
    var screenSetup = ScreenSetupValues()
    /// Scale calibrations (points per mm by screen key), mirrored from AppSettings.
    var physicalCalibrations: [String: Double] {
        get { screenSetup.pointsPerMMByScreen }
        set { screenSetup.pointsPerMMByScreen = newValue }
    }

    // MARK: Camera mounting detection

    /// A detected camera rotation waiting to be confirmed (auto-detection)
    /// or stored (manual re-detect from Screen setup).
    private(set) var mountingSuggestion: CameraMountingSuggestion?
    /// True while a manual re-detect is running. The stored mounting rotation
    /// is not applied meanwhile, so the detector sees the raw roll.
    private(set) var isRedetectingMounting = false
    /// Set when a manual re-detect could not decide within its time limit.
    private(set) var mountingDetectionFailed = false

    // MARK: Recording

    private(set) var isRecording = false
    @ObservationIgnored private(set) var recordedSamples: [EyeSample] = []

    // MARK: Private

    @ObservationIgnored private let arSession = ARSession()
    @ObservationIgnored private var lastTimestamp: Double?
    @ObservationIgnored private var rateWindow: [Double] = []
    @ObservationIgnored private var framesSinceRateUpdate = 0
    @ObservationIgnored private var activeClients = 0
    @ObservationIgnored private var rollSmoother = RollSmoother()
    @ObservationIgnored private var mountingDetector = CameraMountingDetector()
    @ObservationIgnored private var mountingDetectorKey: String?
    /// Screens auto-detection already settled this app session (upright, or
    /// the user answered the prompt).
    @ObservationIgnored private var mountingCheckedKeys: Set<String> = []
    @ObservationIgnored private var redetectStartedAt: Double?
    /// Manual re-detect gives up after this many seconds without a clear result.
    static let redetectTimeoutS = 8.0

    override init() {
        super.init()
        arSession.delegate = self
        arSession.delegateQueue = .main
    }

    // MARK: Lifecycle

    /// Starts tracking. Calls are reference counted so nested screens can
    /// each call start/stop without stopping each other.
    func start() {
        activeClients += 1
        guard !isRunning else { return }
        guard Self.isSupported else {
            errorMessage = NSLocalizedString("eyeLab.error.unsupported", comment: "Face tracking not supported")
            return
        }
        let config = ARFaceTrackingConfiguration()
        config.isLightEstimationEnabled = false
        config.maximumNumberOfTrackedFaces = 1
        if let fastest = ARFaceTrackingConfiguration.supportedVideoFormats.max(by: { $0.framesPerSecond < $1.framesPerSecond }) {
            config.videoFormat = fastest
            nominalFrameRate = Double(fastest.framesPerSecond)
        }
        resetStatistics()
        errorMessage = nil
        arSession.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
    }

    func stop() {
        activeClients = max(0, activeClients - 1)
        guard activeClients == 0, isRunning else { return }
        arSession.pause()
        isRunning = false
        isRecording = false
        latestSample = nil
        stimulus = .idle
        cancelMountingRedetect()
    }

    func resetStatistics() {
        lastTimestamp = nil
        rollSmoother.reset()
        mountingDetector.reset()
        rateWindow = []
        framesSinceRateUpdate = 0
        droppedFrameCount = 0
        effectiveSampleRate = 0
    }

    // MARK: Recording

    func beginRecording() {
        recordedSamples = []
        recordedSamples.reserveCapacity(4000)
        recordedCount = 0
        isRecording = true
    }

    /// Stops recording and returns everything captured since `beginRecording`.
    @discardableResult
    func endRecording() -> [EyeSample] {
        isRecording = false
        let samples = recordedSamples
        recordedSamples = []
        recordedCount = 0
        return samples
    }

    /// Marks every sample of a trial as discarded (kept for continuity).
    func discardTrial(_ trialIndex: Int) {
        for i in recordedSamples.indices where recordedSamples[i].stimulus.trialIndex == trialIndex {
            recordedSamples[i].stimulus.phase = .discarded
        }
    }

    // MARK: Frame processing

    fileprivate func ingest(_ raw: RawFaceFrame) {
        updateRate(raw.timestamp)

        guard var geometry = ScreenGeometryReader.current(setup: screenSetup) else { return }
        if isRedetectingMounting {
            // Measure the raw roll: no stored rotation applied while re-detecting.
            geometry.cameraMountingRotationDeg = nil
        }
        if geometry != self.geometry {
            // A different screen or camera rotation changes what roll means:
            // do not smooth across it.
            if geometry.screenKey != self.geometry?.screenKey
                || geometry.appliedMountingRotationDeg != self.geometry?.appliedMountingRotationDeg {
                rollSmoother.reset()
            }
            self.geometry = geometry
        }

        var sample = EyeSampleBuilder.build(raw: raw, geometry: geometry, stimulus: stimulus,
                                            correction: correction, flipHorizontal: flipHorizontal)
        let tracked = sample.faceDetected && sample.isTracked
        sample.smoothedHeadRollDeg = rollSmoother.add(rollDeg: sample.headRollDeg, at: raw.timestamp,
                                                      tracked: tracked)
        if !tracked { sample.smoothedHeadRollDeg = nil }
        latestSample = sample
        detectMounting(sample: sample, geometry: geometry)
        if isRecording {
            recordedSamples.append(sample)
            recordedCount = recordedSamples.count
        }
    }

    // MARK: Camera mounting

    /// Starts a manual re-detect for the current screen (Screen setup).
    func redetectMounting() {
        mountingSuggestion = nil
        mountingDetectionFailed = false
        mountingDetector.reset()
        mountingDetectorKey = nil
        redetectStartedAt = nil
        isRedetectingMounting = true
    }

    func cancelMountingRedetect() {
        isRedetectingMounting = false
        redetectStartedAt = nil
        mountingDetector.reset()
    }

    /// The user answered the prompt (or Screen setup stored a manual
    /// result): stop suggesting for that screen this app session.
    func clearMountingSuggestion() {
        if let key = mountingSuggestion?.screenKey { mountingCheckedKeys.insert(key) }
        mountingSuggestion = nil
    }

    /// Auto-detection runs only when no rotation is stored for the current
    /// screen; manual re-detect runs whenever requested. Fine offsets are
    /// never produced: the detector only answers in quarter turns.
    private func detectMounting(sample: EyeSample, geometry: ScreenGeometry) {
        let key = geometry.screenKey
        let manual = isRedetectingMounting
        guard manual || (screenSetup.mountingRotationByScreen[key] == nil
                         && !mountingCheckedKeys.contains(key)
                         && mountingSuggestion?.screenKey != key) else { return }
        if mountingDetectorKey != key {
            mountingDetector.reset()
            mountingDetectorKey = key
        }
        if manual {
            if redetectStartedAt == nil { redetectStartedAt = sample.frameTimestamp }
            if let start = redetectStartedAt, sample.frameTimestamp - start > Self.redetectTimeoutS {
                cancelMountingRedetect()
                mountingDetectionFailed = true
                return
            }
        }
        let tracked = sample.faceDetected && sample.isTracked
        switch mountingDetector.add(rollDeg: sample.headRollDeg, at: sample.frameTimestamp, tracked: tracked) {
        case .pending, .unclear:
            break
        case .upright:
            if manual {
                cancelMountingRedetect()
                mountingSuggestion = CameraMountingSuggestion(screenKey: key, degrees: 0, isManual: true)
            } else {
                mountingCheckedKeys.insert(key)
            }
        case .rotated(let degrees):
            if manual { cancelMountingRedetect() }
            mountingSuggestion = CameraMountingSuggestion(screenKey: key, degrees: degrees, isManual: manual)
        }
    }

    private func updateRate(_ timestamp: Double) {
        if let last = lastTimestamp {
            droppedFrameCount += EyeLabMetrics.droppedFrames(gap: timestamp - last, nominalRateHz: nominalFrameRate)
        }
        lastTimestamp = timestamp
        rateWindow.append(timestamp)
        // Keep roughly the last second.
        while let first = rateWindow.first, timestamp - first > 1.0 { rateWindow.removeFirst() }
        framesSinceRateUpdate += 1
        if framesSinceRateUpdate >= 15 {
            framesSinceRateUpdate = 0
            effectiveSampleRate = EyeLabMetrics.effectiveRateHz(rateWindow) ?? 0
        }
    }

    fileprivate func fail(_ message: String) {
        errorMessage = message
        isRunning = false
        isRecording = false
    }

    fileprivate func setInterrupted(_ interrupted: Bool) {
        errorMessage = interrupted
            ? NSLocalizedString("eyeLab.error.interrupted", comment: "Tracking interrupted message")
            : nil
    }
}

// MARK: - ARSessionDelegate

extension FaceTrackingSession: ARSessionDelegate {

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let raw = Self.makeRawFrame(frame)
        // delegateQueue is .main, so this always runs on the main thread.
        MainActor.assumeIsolated {
            self.ingest(raw)
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        MainActor.assumeIsolated {
            self.fail(message)
        }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        MainActor.assumeIsolated {
            self.setInterrupted(true)
        }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        MainActor.assumeIsolated {
            self.setInterrupted(false)
        }
    }

    /// Copies what we need out of the ARFrame (which must not be retained).
    nonisolated private static func makeRawFrame(_ frame: ARFrame) -> RawFaceFrame {
        var matrices: [ScreenOrientation: simd_float4x4] = [:]
        for orientation in ScreenOrientation.allCases {
            matrices[orientation] = frame.camera.viewMatrix(for: orientation.uiInterfaceOrientation)
        }
        var face: RawFace?
        if let anchor = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first {
            face = RawFace(worldFromFace: anchor.transform,
                           faceFromLeftEye: anchor.leftEyeTransform,
                           faceFromRightEye: anchor.rightEyeTransform,
                           lookAtPoint: anchor.lookAtPoint,
                           isTracked: anchor.isTracked,
                           blinkLeft: anchor.blendShapes[.eyeBlinkLeft]?.floatValue ?? 0,
                           blinkRight: anchor.blendShapes[.eyeBlinkRight]?.floatValue ?? 0)
        }
        return RawFaceFrame(timestamp: frame.timestamp,
                            receivedAt: CACurrentMediaTime(),
                            cameraFromWorld: matrices,
                            face: face)
    }
}
