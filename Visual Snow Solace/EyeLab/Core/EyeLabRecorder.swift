// EyeLabRecorder.swift
// Visual Snow Solace
//
// Persists Eye Lab runs as JSON in Application Support/EyeLab (excluded
// from backups, file protection on) and exports raw samples as CSV for
// user-initiated sharing. Nothing is ever uploaded by the app.

import Foundation
import Observation

// MARK: - Models

nonisolated struct EyeLabMetric: Codable, Hashable, Sendable, Identifiable {
    var key: String
    var value: Double
    var unit: String
    /// Shown in the runs list.
    var isHeadline: Bool = false

    var id: String { key }
}

/// Everything stored about one run.
nonisolated struct EyeLabRun: Codable, Identifiable, Sendable {
    var id: UUID
    var testId: String
    var date: Date
    var deviceModel: String
    var systemVersion: String
    /// "likelyUnfolded" / "standardOrFolded", from the screen aspect ratio.
    var foldStateGuess: String
    var geometry: ScreenGeometry
    var nominalFrameRate: Double
    /// Correction that was active while the run was recorded (gazeCorrected).
    var appliedCorrection: AffineCorrection?
    /// Correction this run learned (sensor accuracy test).
    var learnedCorrection: AffineCorrection?
    var metrics: [EyeLabMetric]
    var verdict: String?
    var samples: [EyeSample]
    /// Camera mounting rotation applied while recording (0/90/180/270°);
    /// nil when none was stored for the screen (0° applied) or in older runs.
    var mountingRotationDeg: Int? = nil
    /// Where the camera position came from (table / user / fallback).
    var cameraPositionSource: CameraPositionSource? = nil
    /// How the screen's scale calibration was measured (axis, reference,
    /// length); nil when the screen was not calibrated by the user.
    var scaleCalibration: ScaleCalibrationInfo? = nil

    /// Copies the screen-setup metadata from `geometry` and `setup`.
    mutating func recordScreenSetup(geometry: ScreenGeometry, setup: ScreenSetupValues) {
        mountingRotationDeg = geometry.cameraMountingRotationDeg
        cameraPositionSource = geometry.cameraPositionSource
        scaleCalibration = geometry.scaleSource == .userCalibrated
            ? setup.scaleCalibrationByScreen[geometry.screenKey] : nil
    }

    var summary: EyeLabRunSummary {
        EyeLabRunSummary(id: id, testId: testId, date: date, deviceModel: deviceModel,
                         foldStateGuess: foldStateGuess, screenKey: geometry.screenKey,
                         metrics: metrics, verdict: verdict, sampleCount: samples.count,
                         learnedCorrection: learnedCorrection)
    }
}

/// Lightweight listing entry, stored next to each run so the history
/// screen never has to decode raw samples.
nonisolated struct EyeLabRunSummary: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var testId: String
    var date: Date
    var deviceModel: String
    var foldStateGuess: String
    var screenKey: String
    var metrics: [EyeLabMetric]
    var verdict: String?
    var sampleCount: Int
    var learnedCorrection: AffineCorrection?

    var headlineMetrics: [EyeLabMetric] { metrics.filter(\.isHeadline) }

    func metric(_ key: String) -> EyeLabMetric? { metrics.first { $0.key == key } }

    static func == (lhs: EyeLabRunSummary, rhs: EyeLabRunSummary) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - CSV

nonisolated enum EyeSampleCSV {

    static let header: [String] = [
        "frame_timestamp_s", "received_at_s", "face_detected", "is_tracked",
        "head_x_m", "head_y_m", "head_z_m", "head_yaw_deg", "head_pitch_deg", "head_roll_deg",
        "left_eye_yaw_deg", "left_eye_pitch_deg", "right_eye_yaw_deg", "right_eye_pitch_deg",
        "look_at_x_m", "look_at_y_m", "look_at_z_m",
        "eye_mid_x_m", "eye_mid_y_m", "eye_mid_z_m", "distance_cm",
        "gaze_left_x_pt", "gaze_left_y_pt", "gaze_right_x_pt", "gaze_right_y_pt",
        "gaze_combined_x_pt", "gaze_combined_y_pt", "gaze_corrected_x_pt", "gaze_corrected_y_pt",
        "vergence_deg", "blink_left", "blink_right", "is_blinking",
        "target_id", "target_x_pt", "target_y_pt", "trial_index", "repetition", "phase",
        // Appended last so existing column positions do not move.
        "head_roll_smoothed_deg",
    ]

    static func row(_ s: EyeSample) -> [String] {
        [
            num(s.frameTimestamp, 6), num(s.receivedAt, 6), bool(s.faceDetected), bool(s.isTracked),
            num(s.headPosition.x), num(s.headPosition.y), num(s.headPosition.z),
            num(s.headYawDeg), num(s.headPitchDeg), num(s.headRollDeg),
            num(s.leftEyeYawDeg), num(s.leftEyePitchDeg), num(s.rightEyeYawDeg), num(s.rightEyePitchDeg),
            num(s.lookAtPoint.x), num(s.lookAtPoint.y), num(s.lookAtPoint.z),
            num(s.eyeMidpoint.x), num(s.eyeMidpoint.y), num(s.eyeMidpoint.z), num(s.distanceCm),
            num(s.gazeLeft?.x), num(s.gazeLeft?.y), num(s.gazeRight?.x), num(s.gazeRight?.y),
            num(s.gazeCombined?.x), num(s.gazeCombined?.y), num(s.gazeCorrected?.x), num(s.gazeCorrected?.y),
            num(s.vergenceDeg), num(s.blinkLeft), num(s.blinkRight), bool(s.isBlinking),
            escape(s.stimulus.targetId ?? ""), num(s.stimulus.target?.x), num(s.stimulus.target?.y),
            s.stimulus.trialIndex.map(String.init) ?? "", s.stimulus.repetition.map(String.init) ?? "",
            s.stimulus.phase.rawValue,
            num(s.smoothedHeadRollDeg),
        ]
    }

    static func document(_ samples: [EyeSample]) -> String {
        var lines = [header.joined(separator: ",")]
        lines.reserveCapacity(samples.count + 1)
        for s in samples { lines.append(row(s).joined(separator: ",")) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Locale-independent number formatting ("." decimal separator).
    static func num(_ v: Double?, _ decimals: Int = 4) -> String {
        guard let v, v.isFinite else { return "" }
        return String(format: "%.\(decimals)f", v)
    }

    static func bool(_ b: Bool) -> String { b ? "1" : "0" }

    static func escape(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

// MARK: - Recorder

@Observable
final class EyeLabRecorder {
    static let shared = EyeLabRecorder()

    private(set) var runs: [EyeLabRunSummary] = []
    private(set) var lastError: String?

    @ObservationIgnored let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? Self.defaultDirectory
        reload()
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("EyeLab", isDirectory: true)
    }

    nonisolated static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    nonisolated static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func runURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).run.json") }
    private func summaryURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).summary.json") }

    private func ensureDirectory() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            var dir = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
    }

    func reload() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            runs = []
            return
        }
        let decoder = Self.makeDecoder()
        runs = files
            .filter { $0.lastPathComponent.hasSuffix(".summary.json") }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(EyeLabRunSummary.self, from: data)
            }
            .sorted { $0.date > $1.date }
    }

    /// Saves `run`, adding passive head-posture metrics (HeadPostureMonitor)
    /// for every test. Returns the run as stored.
    @discardableResult
    func save(_ run: EyeLabRun) throws -> EyeLabRun {
        var run = run
        HeadPostureMonitor.attach(to: &run)
        try ensureDirectory()
        let encoder = Self.makeEncoder()
        try encoder.encode(run).write(to: runURL(run.id), options: [.atomic, .completeFileProtection])
        try encoder.encode(run.summary).write(to: summaryURL(run.id), options: [.atomic, .completeFileProtection])
        lastError = nil
        reload()
        return run
    }

    func load(id: UUID) throws -> EyeLabRun {
        let data = try Data(contentsOf: runURL(id))
        return try Self.makeDecoder().decode(EyeLabRun.self, from: data)
    }

    func delete(id: UUID) {
        try? FileManager.default.removeItem(at: runURL(id))
        try? FileManager.default.removeItem(at: summaryURL(id))
        reload()
    }

    func deleteAll() {
        for run in runs { delete(id: run.id) }
    }

    /// Writes the run's raw samples to a temporary CSV for ShareLink.
    func exportCSV(_ run: EyeLabRun) throws -> URL {
        let url = exportURL(for: run, ext: "csv")
        try EyeSampleCSV.document(run.samples).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Writes the complete run (metadata, metrics, samples) as JSON for ShareLink.
    func exportJSON(_ run: EyeLabRun) throws -> URL {
        let url = exportURL(for: run, ext: "json")
        let encoder = Self.makeEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(run).write(to: url, options: .atomic)
        return url
    }

    private func exportURL(for run: EyeLabRun, ext: String) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "EyeLab-\(run.testId)-\(formatter.string(from: run.date)).\(ext)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("EyeLabExport", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }
}
