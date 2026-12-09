// AnaglyphColorEditor.swift
// Visual Snow Solace
//
// Reusable fine-tune color control for the anaglyph glasses features. Edits a
// Binding<StoredColor> in HSB, RGB or hex, with exact numeric entry and
// -/+ step buttons (press-and-hold to repeat). Canonical storage is RGB;
// HSB is derived, and the last defined hue / saturation is remembered so they
// survive passing through gray or black.

import SwiftUI
import UIKit

// MARK: - Color editor

struct AnaglyphColorEditor: View {
    @Binding var color: StoredColor
    var swatchHeight: CGFloat = 140

    private enum Mode: String, CaseIterable, Identifiable {
        case hsb, rgb, hex
        var id: String { rawValue }
        var title: String { anaglyphLocalized("anaglyphEditor.mode.\(rawValue)") }
    }

    @State private var mode: Mode = .hsb
    /// Value when the editor opened; target of "Revert".
    @State private var original: StoredColor
    @State private var lastHue: Double
    @State private var lastSaturation: Double
    @State private var hexText: String
    @FocusState private var hexFocused: Bool

    init(color: Binding<StoredColor>, swatchHeight: CGFloat = 140) {
        _color = color
        self.swatchHeight = swatchHeight
        let value = color.wrappedValue
        let hsb = value.hsb
        _original = State(initialValue: value)
        _lastHue = State(initialValue: hsb.h)
        _lastSaturation = State(initialValue: hsb.s)
        _hexText = State(initialValue: value.hexString)
    }

    // MARK: Derived HSB

    /// HSB for display. Hue is held at the last user-set value while it is
    /// undefined (gray / black); saturation likewise while black.
    private var displayHSB: (h: Double, s: Double, b: Double) {
        let derived = color.hsb
        let hue = (derived.s > 1e-9 && derived.b > 1e-9) ? derived.h : lastHue
        let sat = derived.b > 1e-9 ? derived.s : lastSaturation
        return (hue, sat, derived.b)
    }

    private func setHSB(h: Double? = nil, s: Double? = nil, b: Double? = nil) {
        let current = displayHSB
        let hue = h ?? current.h
        let sat = s ?? current.s
        lastHue = hue
        lastSaturation = sat
        color = StoredColor(hue: hue, saturation: sat, brightness: b ?? current.b)
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 16)
                .fill(color.color)
                .frame(height: swatchHeight)
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.5), lineWidth: 1))
                .accessibilityLabel(String(format: anaglyphLocalized("anaglyphEditor.swatch.accessibility"), color.hexString))

            Picker(anaglyphLocalized("anaglyphEditor.mode.label"), selection: $mode) {
                ForEach(Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            switch mode {
            case .hsb: hsbControls
            case .rgb: rgbControls
            case .hex: hexControls
            }

            HStack {
                Button {
                    color = original
                } label: {
                    Label(anaglyphLocalized("anaglyphEditor.revert"), systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .disabled(color == original)

                Spacer()
                Text(color.hexString)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: color) { _, newValue in
            let hsb = newValue.hsb
            if hsb.s > 1e-9 && hsb.b > 1e-9 { lastHue = hsb.h }
            if hsb.b > 1e-9 { lastSaturation = hsb.s }
            if !hexFocused { hexText = newValue.hexString }
        }
        .onChange(of: mode) { _, _ in hexText = color.hexString }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(anaglyphLocalized("anaglyphCal.done")) {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
        }
    }

    // MARK: HSB

    private var hsbControls: some View {
        VStack(spacing: 10) {
            AnaglyphValueRow(title: anaglyphLocalized("anaglyphCal.hue"),
                             value: Binding(get: { displayHSB.h * 360 }, set: { setHSB(h: $0 / 360) }),
                             range: 0...360, unit: "°")
            AnaglyphValueRow(title: anaglyphLocalized("anaglyphEditor.saturation"),
                             value: Binding(get: { displayHSB.s * 100 }, set: { setHSB(s: $0 / 100) }),
                             range: 0...100, unit: "%")
            AnaglyphValueRow(title: anaglyphLocalized("anaglyphCal.brightness"),
                             value: Binding(get: { displayHSB.b * 100 }, set: { setHSB(b: $0 / 100) }),
                             range: 0...100, unit: "%")
        }
    }

    // MARK: RGB

    private var rgbControls: some View {
        VStack(spacing: 10) {
            AnaglyphValueRow(title: anaglyphLocalized("anaglyphCal.red"),
                             value: Binding(get: { color.r * 255 }, set: { color.r = $0 / 255 }),
                             range: 0...255)
            AnaglyphValueRow(title: anaglyphLocalized("anaglyphCal.green"),
                             value: Binding(get: { color.g * 255 }, set: { color.g = $0 / 255 }),
                             range: 0...255)
            AnaglyphValueRow(title: anaglyphLocalized("anaglyphCal.blue"),
                             value: Binding(get: { color.b * 255 }, set: { color.b = $0 / 255 }),
                             range: 0...255)
        }
    }

    // MARK: Hex

    private var hexIsValid: Bool { StoredColor(hex: hexText) != nil }

    private var hexControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(anaglyphLocalized("anaglyphEditor.hex")).font(.subheadline)
            TextField("#RRGGBB", text: $hexText)
                .font(.system(.title3, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused($hexFocused)
                .onChange(of: hexText) { _, text in
                    if hexFocused, let parsed = StoredColor(hex: text) { color = parsed }
                }
                .onSubmit { hexText = color.hexString }
                .onChange(of: hexFocused) { _, focused in
                    if !focused { hexText = color.hexString }
                }
            if !hexIsValid {
                Text(anaglyphLocalized("anaglyphEditor.hex.invalid"))
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }
}

// MARK: - Slider row with -/+ and numeric entry

/// Slider + minus/plus step buttons + exact numeric field, in display units.
struct AnaglyphValueRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit: String = ""
    var step: Double = 1

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline)
            HStack(spacing: 4) {
                AnaglyphStepButton(systemImage: "minus.circle",
                                   label: String(format: anaglyphLocalized("anaglyphEditor.decrease"), title)) {
                    nudge(-step)
                }
                Slider(value: Binding(get: { value }, set: { value = $0 }), in: range, step: step)
                    .accessibilityLabel(title)
                AnaglyphStepButton(systemImage: "plus.circle",
                                   label: String(format: anaglyphLocalized("anaglyphEditor.increase"), title)) {
                    nudge(step)
                }
                HStack(spacing: 1) {
                    TextField("", text: $text)
                        .keyboardType(range.lowerBound < 0 ? .numbersAndPunctuation : .numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 44)
                        .focused($focused)
                        .onSubmit(commit)
                        .accessibilityLabel(String(format: anaglyphLocalized("anaglyphEditor.value.accessibility"), title))
                    if !unit.isEmpty {
                        Text(unit).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .onAppear { text = formatted(value) }
        .onChange(of: value) { _, newValue in
            if !focused { text = formatted(newValue) }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { commit() }
        }
    }

    private func formatted(_ v: Double) -> String { String(Int(v.rounded())) }

    private func nudge(_ delta: Double) {
        value = min(max(value.rounded() + delta, range.lowerBound), range.upperBound)
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let parsed = Double(trimmed) {
            value = min(max(parsed.rounded(), range.lowerBound), range.upperBound)
        }
        text = formatted(value)
    }
}

/// Round -/+ button that fires once on press and repeats while held.
struct AnaglyphStepButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    @State private var pressing = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Image(systemName: systemImage)
            .font(.title2)
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressing else { return }
                        pressing = true
                        action()
                        repeatTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            while !Task.isCancelled {
                                action()
                                try? await Task.sleep(nanoseconds: 70_000_000)
                            }
                        }
                    }
                    .onEnded { _ in stop() }
            )
            .onDisappear(perform: stop)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }

    private func stop() {
        pressing = false
        repeatTask?.cancel()
        repeatTask = nil
    }
}

// MARK: - Background quick buttons

/// Black / Dark Gray / White shortcuts for the exercise background.
struct AnaglyphBackgroundPresets: View {
    @Binding var color: StoredColor

    private struct Option: Identifiable {
        let id: String
        let color: StoredColor
        let titleKey: String
    }

    private let options: [Option] = [
        Option(id: "black", color: .black, titleKey: "anaglyphCal.background.black"),
        Option(id: "darkGray", color: .darkGray, titleKey: "anaglyphCal.background.darkGray"),
        Option(id: "white", color: .white, titleKey: "anaglyphBackground.white")
    ]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options) { option in
                Button {
                    color = option.color
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(option.color.color)
                            .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                            .frame(width: 16, height: 16)
                        Text(anaglyphLocalized(option.titleKey))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if color == option.color {
                            Image(systemName: "checkmark").font(.caption.bold())
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
}

// MARK: - Balance control

/// Per-eye brightness balance (-1...1) with numeric entry.
struct AnaglyphBalanceControl: View {
    @Binding var balance: Double
    var showsNote = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AnaglyphValueRow(title: anaglyphLocalized("anaglyphBalance.title"),
                             value: Binding(get: { balance * 100 }, set: { balance = $0 / 100 }),
                             range: -100...100, unit: "%")
            HStack {
                Text(anaglyphLocalized("anaglyphBalance.dimLeft"))
                Spacer()
                Button(anaglyphLocalized("anaglyphBalance.center")) { balance = 0 }
                    .disabled(balance == 0)
                Spacer()
                Text(anaglyphLocalized("anaglyphBalance.dimRight"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if showsNote {
                Text(anaglyphLocalized("anaglyphBalance.note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Screen & summary row

/// Full-screen wrapper used when pushing the editor (e.g. from Settings).
struct AnaglyphColorEditorScreen: View {
    let title: String
    @Binding var color: StoredColor
    var showsBackgroundPresets = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if showsBackgroundPresets {
                    AnaglyphBackgroundPresets(color: $color)
                }
                AnaglyphColorEditor(color: $color)
            }
            .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings-style row: label, swatch and hex value.
struct AnaglyphColorSummaryRow: View {
    let title: String
    let color: StoredColor

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Circle()
                .fill(color.color)
                .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text(color.hexString)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
