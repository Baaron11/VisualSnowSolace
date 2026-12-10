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

    /// Human-readable name for a stored metric key.
    static func metricName(_ key: String) -> String {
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
        let decimals = (metric.unit == "Hz" || metric.unit == "%" || metric.unit == "cm" || metric.unit.isEmpty) ? 0 : 2
        let number = String(format: "%.\(decimals)f", metric.value)
        if metric.unit.isEmpty { return number }
        return metric.unit.hasPrefix("°") ? number + metric.unit : "\(number) \(metric.unit)"
    }
}
