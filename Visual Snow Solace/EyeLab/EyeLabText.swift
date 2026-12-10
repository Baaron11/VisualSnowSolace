// EyeLabText.swift
// Visual Snow Solace
//
// Localized display strings for Eye Lab values that come from Core
// (enums and metric keys), so Core stays free of UI text.

import Foundation

enum EyeLabText {

    static func guardMessage(_ status: GuardStatus) -> String {
        switch status {
        case .ok: return NSLocalizedString("eyeLab.guard.ok", comment: "Position is good")
        case .noFace: return NSLocalizedString("eyeLab.guard.noFace", comment: "Face not found")
        case .tooClose: return NSLocalizedString("eyeLab.guard.tooClose", comment: "Phone too close")
        case .tooFar: return NSLocalizedString("eyeLab.guard.tooFar", comment: "Phone too far")
        case .tilted: return NSLocalizedString("eyeLab.guard.tilted", comment: "Phone or head tilted")
        }
    }

    static func scaleSource(_ source: PhysicalScaleSource) -> String {
        switch source {
        case .userCalibrated: return NSLocalizedString("eyeLab.scale.userCalibrated", comment: "Scale from card calibration")
        case .modelTable: return NSLocalizedString("eyeLab.scale.modelTable", comment: "Scale from device table")
        case .estimated: return NSLocalizedString("eyeLab.scale.estimated", comment: "Scale estimated")
        }
    }

    static func cameraPositionSource(_ source: CameraPositionSource) -> String {
        switch source {
        case .table: return NSLocalizedString("eyeLab.camera.source.table", comment: "Camera position from device table")
        case .user: return NSLocalizedString("eyeLab.camera.source.user", comment: "Camera position set by the user")
        case .fallback: return NSLocalizedString("eyeLab.camera.source.fallback", comment: "Camera position unknown, top centre")
        }
    }

    /// "90°", or "0° (not set)" when nothing is stored for the screen.
    static func mountingRotation(_ degrees: Int?) -> String {
        guard let degrees else {
            return NSLocalizedString("eyeLab.mounting.notSet", comment: "No camera rotation stored, 0° applied")
        }
        return "\(CameraMounting.normalized(degrees))°"
    }

    /// One line for the menu row: rotation · camera source.
    static func screenSetupSummary(_ g: ScreenGeometry) -> String {
        "\(mountingRotation(g.cameraMountingRotationDeg)) · \(cameraPositionSource(g.cameraPositionSource ?? .fallback))"
    }

    static func scaleAxis(_ axis: ScaleCalibrationAxis) -> String {
        switch axis {
        case .width: return NSLocalizedString("eyeLab.scale.axis.width", comment: "Calibrate across the width")
        case .height: return NSLocalizedString("eyeLab.scale.axis.height", comment: "Calibrate along the height")
        }
    }

    static func scaleReference(_ reference: ScaleCalibrationReference) -> String {
        switch reference {
        case .cardShortSide: return NSLocalizedString("eyeLab.scale.reference.cardShort", comment: "Card short side reference")
        case .cardLongSide: return NSLocalizedString("eyeLab.scale.reference.cardLong", comment: "Card long side reference")
        case .ruler: return NSLocalizedString("eyeLab.scale.reference.ruler", comment: "Ruler reference")
        }
    }

    /// e.g. "Along the height · Card, short side · 53.98 mm".
    static func scaleCalibration(_ info: ScaleCalibrationInfo) -> String {
        String(format: "%@ · %@ · %.2f mm", scaleAxis(info.axis), scaleReference(info.reference), info.referenceMM)
    }

    static func foldState(_ code: String) -> String {
        code == "likelyUnfolded"
            ? NSLocalizedString("eyeLab.fold.unfolded", comment: "Fold state: likely unfolded")
            : NSLocalizedString("eyeLab.fold.standard", comment: "Fold state: standard or folded")
    }

    static func verdictTitle(_ verdict: SensorAccuracyVerdict) -> String {
        switch verdict {
        case .promising: return NSLocalizedString("eyeLab.verdict.promising", comment: "Verdict promising")
        case .marginal: return NSLocalizedString("eyeLab.verdict.marginal", comment: "Verdict marginal")
        case .unlikely: return NSLocalizedString("eyeLab.verdict.unlikely", comment: "Verdict unlikely")
        case .insufficientData: return NSLocalizedString("eyeLab.verdict.insufficient", comment: "Verdict insufficient data")
        }
    }

    static func verdictDetail(_ verdict: SensorAccuracyVerdict) -> String {
        switch verdict {
        case .promising: return NSLocalizedString("eyeLab.verdict.promising.detail", comment: "Verdict promising detail")
        case .marginal: return NSLocalizedString("eyeLab.verdict.marginal.detail", comment: "Verdict marginal detail")
        case .unlikely: return NSLocalizedString("eyeLab.verdict.unlikely.detail", comment: "Verdict unlikely detail")
        case .insufficientData: return NSLocalizedString("eyeLab.verdict.insufficient.detail", comment: "Verdict insufficient detail")
        }
    }

    static func testTitle(_ testId: String) -> String {
        EyeLabTestRegistry.test(id: testId)?.title ?? testId
    }

    static func pursuitPath(_ path: EyeLabPursuitPath) -> String {
        switch path {
        case .horizontal: return NSLocalizedString("eyeLab.pursuit.path.horizontal", comment: "Pursuit path")
        case .vertical: return NSLocalizedString("eyeLab.pursuit.path.vertical", comment: "Pursuit path")
        case .diagonal: return NSLocalizedString("eyeLab.pursuit.path.diagonal", comment: "Pursuit path")
        case .figureEight: return NSLocalizedString("eyeLab.pursuit.path.figureEight", comment: "Pursuit path")
        }
    }

    /// One-line habitual head posture, e.g. for the runs list.
    static func habitualTilt(_ p: HeadPostureSummary) -> String {
        String(format: NSLocalizedString("eyeLab.posture.summary", comment: "Habitual tilt: roll %1$+.1f°, yaw %2$+.1f°, pitch %3$+.1f°"),
               p.rollMeanDeg, p.yawMeanDeg, p.pitchMeanDeg)
    }

    /// Human-readable name for a stored metric key.
    static func metricName(_ key: String) -> String {
        if let name = newTestMetricName(key) { return name }
        if key.hasPrefix("point."), key.hasSuffix(".accuracy") || key.hasSuffix(".precision") {
            let parts = key.split(separator: ".")
            let point = parts.count > 1 ? String(parts[1]) : key
            let format = key.hasSuffix(".accuracy")
                ? NSLocalizedString("eyeLab.metric.pointAccuracy", comment: "Per-point accuracy, %@ = point id")
                : NSLocalizedString("eyeLab.metric.pointPrecision", comment: "Per-point precision, %@ = point id")
            return String(format: format, point)
        }
        switch key {
        case "typicalError": return NSLocalizedString("eyeLab.metric.typicalError", comment: "Metric name")
        case "accuracy.combined": return NSLocalizedString("eyeLab.metric.accuracy.combined", comment: "Metric name")
        case "accuracy.left": return NSLocalizedString("eyeLab.metric.accuracy.left", comment: "Metric name")
        case "accuracy.right": return NSLocalizedString("eyeLab.metric.accuracy.right", comment: "Metric name")
        case "precision.combined": return NSLocalizedString("eyeLab.metric.precision.combined", comment: "Metric name")
        case "precision.left": return NSLocalizedString("eyeLab.metric.precision.left", comment: "Metric name")
        case "precision.right": return NSLocalizedString("eyeLab.metric.precision.right", comment: "Metric name")
        case "accuracy.corrected": return NSLocalizedString("eyeLab.metric.accuracy.corrected", comment: "Metric name")
        case "accuracy.crossValidated": return NSLocalizedString("eyeLab.metric.accuracy.crossValidated", comment: "Metric name")
        case "lost": return NSLocalizedString("eyeLab.metric.lost", comment: "Metric name")
        case "blink": return NSLocalizedString("eyeLab.metric.blink", comment: "Metric name")
        case "rate": return NSLocalizedString("eyeLab.metric.rate", comment: "Metric name")
        case "rate.nominal": return NSLocalizedString("eyeLab.metric.rate.nominal", comment: "Metric name")
        case "dropped": return NSLocalizedString("eyeLab.metric.dropped", comment: "Metric name")
        case "fixation.bcea": return NSLocalizedString("eyeLab.metric.fixation.bcea", comment: "Metric name")
        case "fixation.sd": return NSLocalizedString("eyeLab.metric.fixation.sd", comment: "Metric name")
        case "vergence.mean": return NSLocalizedString("eyeLab.metric.vergence.mean", comment: "Metric name")
        case "vergence.sd": return NSLocalizedString("eyeLab.metric.vergence.sd", comment: "Metric name")
        case "distance.mean": return NSLocalizedString("eyeLab.metric.distance.mean", comment: "Metric name")
        default: return key
        }
    }

    static func metricValue(_ metric: EyeLabMetric) -> String {
        let decimals: Int
        switch metric.unit {
        case "Hz", "%":
            decimals = 0
        case "cm":
            // NPC and alignment distances are read to the millimetre.
            decimals = metric.key.hasPrefix("npc.") || metric.key.hasPrefix("align.") ? 1 : 0
        case "":
            // Counts are integers; ratios such as pursuit gain are not.
            decimals = metric.value == metric.value.rounded() ? 0 : 2
        case "Δ", "°/s":
            decimals = 1
        default:
            decimals = 2
        }
        let number = String(format: "%.\(decimals)f", metric.value)
        if metric.unit.isEmpty { return number }
        return metric.unit.hasPrefix("°") ? number + metric.unit : "\(number) \(metric.unit)"
    }

    // MARK: Metric names for the alignment, NPC, pursuit and posture tests

    private static func newTestMetricName(_ key: String) -> String? {
        let parts = key.split(separator: ".").map(String.init)
        guard let first = parts.first else { return nil }
        switch first {
        case "align": return alignmentMetricName(parts)
        case "npc": return npcMetricName(parts)
        case "pursuit": return pursuitMetricName(parts)
        case "posture": return postureMetricName(key)
        default: return nil
        }
    }

    /// align.<far|near>.<h|v>.<mean|sd|trialN>, align.<far|near>.<h|v>.mean.raw,
    /// align.<far|near>.<h|v>.trialN.<raw|cross|roll>, align.<block>.<roll|distance>
    private static func alignmentMetricName(_ parts: [String]) -> String? {
        guard parts.count >= 3, let block = AlignmentBlock(rawValue: parts[1]) else { return nil }
        let cm = block.targetDistanceCm
        if parts.count == 3 {
            switch parts[2] {
            case "roll": return String(format: NSLocalizedString("eyeLab.metric.align.roll", comment: "Mean head roll, %.0f cm block"), cm)
            case "distance": return String(format: NSLocalizedString("eyeLab.metric.align.distance", comment: "Mean distance, %.0f cm block"), cm)
            default: return nil
            }
        }
        let axis = parts[2]
        guard axis == "h" || axis == "v" else { return nil }
        let stat = parts[3]
        if parts.count == 5 {
            if stat == "mean", parts[4] == "raw" {
                return String(format: NSLocalizedString("eyeLab.metric.align.\(axis).mean.raw", comment: "Alignment mean before roll correction, %.0f cm block"), cm)
            }
            guard stat.hasPrefix("trial"), let n = Int(stat.dropFirst(5)) else { return nil }
            switch parts[4] {
            case "raw", "cross", "roll":
                return String(format: NSLocalizedString("eyeLab.metric.align.\(axis).trial.\(parts[4])",
                                                        comment: "Alignment trial %1$d detail, %2$.0f cm block"), n, cm)
            default:
                return nil
            }
        }
        if stat == "mean" {
            return String(format: NSLocalizedString("eyeLab.metric.align.\(axis).mean", comment: "Alignment mean, %.0f cm block"), cm)
        }
        if stat == "sd" {
            return String(format: NSLocalizedString("eyeLab.metric.align.\(axis).sd", comment: "Alignment SD, %.0f cm block"), cm)
        }
        if stat.hasPrefix("trial"), let n = Int(stat.dropFirst(5)) {
            return String(format: NSLocalizedString("eyeLab.metric.align.\(axis).trial", comment: "Alignment trial %1$d, %2$.0f cm block"), n, cm)
        }
        return nil
    }

    private static func npcMetricName(_ parts: [String]) -> String? {
        let key = parts.joined(separator: ".")
        switch key {
        case "npc.break.mean": return NSLocalizedString("eyeLab.metric.npc.break.mean", comment: "Metric name")
        case "npc.break.sd": return NSLocalizedString("eyeLab.metric.npc.break.sd", comment: "Metric name")
        case "npc.recovery.mean": return NSLocalizedString("eyeLab.metric.npc.recovery.mean", comment: "Metric name")
        case "npc.recovery.sd": return NSLocalizedString("eyeLab.metric.npc.recovery.sd", comment: "Metric name")
        case "npc.lastTracked": return NSLocalizedString("eyeLab.metric.npc.lastTracked", comment: "Metric name")
        case "npc.upperBounds": return NSLocalizedString("eyeLab.metric.npc.upperBounds", comment: "Metric name")
        case "npc.noBreak": return NSLocalizedString("eyeLab.metric.npc.noBreak", comment: "Metric name")
        case "npc.fatigue.slope": return NSLocalizedString("eyeLab.metric.npc.fatigue.slope", comment: "Metric name")
        default: break
        }
        // npc.repN.break / npc.repN.recovery
        guard parts.count == 3, parts[1].hasPrefix("rep"), let n = Int(parts[1].dropFirst(3)) else { return nil }
        switch parts[2] {
        case "break": return String(format: NSLocalizedString("eyeLab.metric.npc.rep.break", comment: "Repetition %d break"), n)
        case "recovery": return String(format: NSLocalizedString("eyeLab.metric.npc.rep.recovery", comment: "Repetition %d recovery"), n)
        default: return nil
        }
    }

    private static func pursuitMetricName(_ parts: [String]) -> String? {
        // pursuit.seg.<path>.<speed>.<gainL|gainR|sacL|sacR|amplitude>
        if parts.count == 5, parts[1] == "seg", let path = EyeLabPursuitPath(rawValue: parts[2]), let speed = Int(parts[3]) {
            let statKey: String
            switch parts[4] {
            case "gainL": statKey = "eyeLab.metric.pursuit.seg.gainL"
            case "gainR": statKey = "eyeLab.metric.pursuit.seg.gainR"
            case "sacL": statKey = "eyeLab.metric.pursuit.seg.sacL"
            case "sacR": statKey = "eyeLab.metric.pursuit.seg.sacR"
            case "amplitude": statKey = "eyeLab.metric.pursuit.seg.amplitude"
            default: return nil
            }
            return String(format: NSLocalizedString(statKey, comment: "Per-segment pursuit metric, %1$@ path, %2$d speed"),
                          pursuitPath(path), speed)
        }
        let key = parts.joined(separator: ".")
        let known = ["pursuit.gain.left", "pursuit.gain.right", "pursuit.saccades.left", "pursuit.saccades.right",
                     "pursuit.si.gain", "pursuit.si.saccades", "pursuit.gain.leftward", "pursuit.gain.rightward",
                     "pursuit.si.direction", "pursuit.gain.slow", "pursuit.gain.fast", "pursuit.speed.slow",
                     "pursuit.speed.fast", "pursuit.saccadeThreshold"]
        guard known.contains(key) else { return nil }
        return NSLocalizedString("eyeLab.metric.\(key)", comment: "Metric name")
    }

    private static func postureMetricName(_ key: String) -> String? {
        guard HeadPostureMonitor.Key.all.contains(key) else { return nil }
        return NSLocalizedString("eyeLab.metric.\(key)", comment: "Metric name")
    }
}
