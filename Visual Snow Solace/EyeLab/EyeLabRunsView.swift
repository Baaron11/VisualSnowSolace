// EyeLabRunsView.swift
// Visual Snow Solace
//
// History of saved Eye Lab runs with headline metrics, a detail screen with
// every metric, and user-initiated CSV / JSON export through ShareLink.
// Also shows the passive head-posture measurement (HeadPostureMonitor):
// a "habitual tilt" line per run and its trend across runs.

import Charts
import SwiftUI

struct EyeLabRunsView: View {
    private let recorder = EyeLabRecorder.shared
    @State private var confirmDeleteAll = false

    var body: some View {
        List {
            if recorder.runs.isEmpty {
                Text(NSLocalizedString("eyeLab.runs.empty", comment: "No saved runs"))
                    .foregroundStyle(.secondary)
            } else {
                HeadPostureTrendSection(points: HeadPostureMonitor.trend(recorder.runs))

                Section {
                    ForEach(recorder.runs) { run in
                        NavigationLink(destination: EyeLabRunDetailView(summary: run)) {
                            EyeLabRunRow(summary: run)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { recorder.runs[$0].id }
                        for id in ids { recorder.delete(id: id) }
                    }
                } footer: {
                    Text(NSLocalizedString("eyeLab.runs.footer", comment: "Runs list footer about local storage"))
                }
            }

            Section {
                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.runs.title", comment: "Runs list title"))
        .toolbar {
            if !recorder.runs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        confirmDeleteAll = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(NSLocalizedString("eyeLab.runs.deleteAll", comment: "Delete all runs"))
                }
            }
        }
        .confirmationDialog(NSLocalizedString("eyeLab.runs.deleteAll.confirm", comment: "Confirm delete all runs"),
                            isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button(NSLocalizedString("eyeLab.runs.deleteAll", comment: "Delete all runs"), role: .destructive) {
                recorder.deleteAll()
            }
        }
        .onAppear { recorder.reload() }
    }
}

private struct EyeLabRunRow: View {
    let summary: EyeLabRunSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(EyeLabText.testTitle(summary.testId)).font(.headline)
                Spacer()
                Text(summary.date, style: .date).font(.caption).foregroundStyle(.secondary)
            }
            if let verdict = summary.verdict.flatMap(SensorAccuracyVerdict.init(rawValue:)) {
                Text(EyeLabText.verdictTitle(verdict)).font(.subheadline)
            }
            HStack(spacing: 12) {
                ForEach(summary.headlineMetrics) { metric in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(EyeLabText.metricName(metric.key))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(EyeLabText.metricValue(metric))
                            .font(.caption.monospacedDigit())
                    }
                }
            }
            if let posture = HeadPostureMonitor.summary(from: summary.metrics) {
                Label(EyeLabText.habitualTilt(posture), systemImage: "person.crop.circle.badge.questionmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("\(summary.deviceModel) · \(summary.screenKey) · \(EyeLabText.foldState(summary.foldStateGuess))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Detail

struct EyeLabRunDetailView: View {
    let summary: EyeLabRunSummary

    private let recorder = EyeLabRecorder.shared
    private let session = FaceTrackingSession.shared

    @State private var csvURL: URL?
    @State private var jsonURL: URL?
    @State private var loadError: String?
    @State private var appliedCorrection = false

    var body: some View {
        List {
            Section {
                LabeledContent(NSLocalizedString("eyeLab.runs.detail.test", comment: "Test label"),
                               value: EyeLabText.testTitle(summary.testId))
                LabeledContent(NSLocalizedString("eyeLab.runs.detail.date", comment: "Date label")) {
                    Text(summary.date, format: .dateTime)
                }
                LabeledContent(NSLocalizedString("eyeLab.runs.detail.device", comment: "Device label"),
                               value: summary.deviceModel)
                LabeledContent(NSLocalizedString("eyeLab.runs.detail.screen", comment: "Screen label"),
                               value: "\(summary.screenKey) · \(EyeLabText.foldState(summary.foldStateGuess))")
                LabeledContent(NSLocalizedString("eyeLab.runs.detail.samples", comment: "Sample count label"),
                               value: "\(summary.sampleCount)")
                if let verdict = summary.verdict.flatMap(SensorAccuracyVerdict.init(rawValue:)) {
                    LabeledContent(NSLocalizedString("eyeLab.runs.detail.verdict", comment: "Verdict label"),
                                   value: EyeLabText.verdictTitle(verdict))
                }
            }

            if let posture = HeadPostureMonitor.summary(from: summary.metrics) {
                Section {
                    postureRow(NSLocalizedString("eyeLab.posture.roll", comment: "Head roll"), posture.rollMeanDeg, posture.rollSDDeg)
                    postureRow(NSLocalizedString("eyeLab.posture.yaw", comment: "Head yaw"), posture.yawMeanDeg, posture.yawSDDeg)
                    postureRow(NSLocalizedString("eyeLab.posture.pitch", comment: "Head pitch"), posture.pitchMeanDeg, posture.pitchSDDeg)
                } header: {
                    Text(NSLocalizedString("eyeLab.posture.header", comment: "Habitual head posture section"))
                } footer: {
                    Text(NSLocalizedString("eyeLab.posture.footer", comment: "How posture is measured"))
                }
            }

            Section {
                ForEach(summary.metrics) { metric in
                    LabeledContent(EyeLabText.metricName(metric.key), value: EyeLabText.metricValue(metric))
                }
            } header: {
                Text(NSLocalizedString("eyeLab.runs.detail.metrics", comment: "Metrics section header"))
            }

            if let correction = summary.learnedCorrection {
                Section {
                    Button {
                        session.correction = correction
                        appliedCorrection = true
                    } label: {
                        Label(NSLocalizedString("eyeLab.runs.detail.useCorrection", comment: "Use this run's correction"),
                              systemImage: appliedCorrection ? "checkmark.seal.fill" : "scope")
                    }
                } footer: {
                    Text(NSLocalizedString("eyeLab.runs.detail.useCorrection.footer", comment: "Correction reuse explanation"))
                }
            }

            Section {
                if let csvURL {
                    ShareLink(item: csvURL) {
                        Label(NSLocalizedString("eyeLab.export.csv", comment: "Export raw samples as CSV"),
                              systemImage: "tablecells")
                    }
                }
                if let jsonURL {
                    ShareLink(item: jsonURL) {
                        Label(NSLocalizedString("eyeLab.export.json", comment: "Export full run as JSON"),
                              systemImage: "curlybraces")
                    }
                }
                if let loadError {
                    Text(loadError).foregroundStyle(.red).font(.caption)
                }
            } header: {
                Text(NSLocalizedString("eyeLab.export.header", comment: "Export section header"))
            } footer: {
                Text(NSLocalizedString("eyeLab.export.footer", comment: "Export privacy footer"))
            }

            Section {
                DisclaimerFooter()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(NSLocalizedString("eyeLab.runs.detail.title", comment: "Run detail title"))
        .navigationBarTitleDisplayMode(.inline)
        .task { prepareExports() }
    }

    private func postureRow(_ title: String, _ mean: Double, _ sd: Double?) -> some View {
        LabeledContent(title) {
            Text(sd.map { String(format: "%+.1f° ± %.1f°", mean, $0) } ?? String(format: "%+.1f°", mean))
                .monospacedDigit()
        }
    }

    private func prepareExports() {
        do {
            let run = try recorder.load(id: summary.id)
            csvURL = try recorder.exportCSV(run)
            jsonURL = try recorder.exportJSON(run)
        } catch {
            loadError = error.localizedDescription
        }
    }
}

// MARK: - Head posture trend

/// Habitual head posture across runs (all tests), oldest → newest.
private struct HeadPostureTrendSection: View {
    let points: [HeadPostureTrendPoint]

    private struct ChartPoint: Identifiable {
        let id = UUID()
        let date: Date
        let value: Double
        let series: String
    }

    private var chartPoints: [ChartPoint] {
        let roll = NSLocalizedString("eyeLab.posture.roll", comment: "Head roll")
        let yaw = NSLocalizedString("eyeLab.posture.yaw", comment: "Head yaw")
        let pitch = NSLocalizedString("eyeLab.posture.pitch", comment: "Head pitch")
        return points.flatMap { p in
            [ChartPoint(date: p.date, value: p.posture.rollMeanDeg, series: roll),
             ChartPoint(date: p.date, value: p.posture.yawMeanDeg, series: yaw),
             ChartPoint(date: p.date, value: p.posture.pitchMeanDeg, series: pitch)]
        }
    }

    var body: some View {
        if let latest = points.last {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(NSLocalizedString("eyeLab.posture.latest", comment: "Latest run label"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(EyeLabText.habitualTilt(latest.posture))
                        .font(.callout.monospacedDigit())
                }
                if points.count > 1 {
                    Chart(chartPoints) { point in
                        LineMark(x: .value(NSLocalizedString("eyeLab.runs.detail.date", comment: "Date"), point.date),
                                 y: .value("°", point.value))
                            .foregroundStyle(by: .value(NSLocalizedString("eyeLab.pursuit.chart.series", comment: "Series"), point.series))
                        PointMark(x: .value(NSLocalizedString("eyeLab.runs.detail.date", comment: "Date"), point.date),
                                  y: .value("°", point.value))
                            .foregroundStyle(by: .value(NSLocalizedString("eyeLab.pursuit.chart.series", comment: "Series"), point.series))
                            .symbolSize(16)
                    }
                    .chartYAxisLabel("°")
                    .frame(height: 180)
                    LabeledContent(NSLocalizedString("eyeLab.posture.meanRoll", comment: "Mean roll across runs")) {
                        Text(String(format: "%+.1f°", EyeLabMath.mean(points.map(\.posture.rollMeanDeg)) ?? 0))
                            .monospacedDigit()
                    }
                    if let slope = HeadPostureMonitor.rollSlopePerRun(points) {
                        LabeledContent(NSLocalizedString("eyeLab.posture.rollTrend", comment: "Roll change per run")) {
                            Text(String(format: "%+.2f°", slope)).monospacedDigit()
                        }
                    }
                }
            } header: {
                Text(NSLocalizedString("eyeLab.posture.header", comment: "Habitual head posture section"))
            } footer: {
                Text(NSLocalizedString("eyeLab.posture.footer", comment: "How posture is measured"))
            }
        }
    }
}
