// AnaglyphSettings.swift
// Visual Snow Solace
//
// Value types backing the anaglyph glasses settings: a Codable color store,
// lens presets, background choice, a draft configuration used by the
// calibration wizard, and the AnaglyphPalette helper that exercises read.
// The single source of truth for the live values is AppSettings.

import SwiftUI
import UIKit

// MARK: - Stored Color

/// RGBA color persisted as plain components so it can round-trip through JSON.
struct StoredColor: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    static let red = StoredColor(r: 1, g: 0, b: 0)
    static let green = StoredColor(r: 0, g: 1, b: 0)
    static let cyan = StoredColor(r: 0, g: 1, b: 1)
    static let blue = StoredColor(r: 0, g: 0, b: 1)

    var color: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = Self.clamp(r)
        self.g = Self.clamp(g)
        self.b = Self.clamp(b)
        self.a = Self.clamp(a)
    }

    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        if !UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            var white: CGFloat = 0
            if UIColor(color).getWhite(&white, alpha: &alpha) {
                red = white; green = white; blue = white
            }
        }
        self.init(r: Double(red), g: Double(green), b: Double(blue), a: Double(alpha))
    }

    init(hue: Double, saturation: Double, brightness: Double) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        UIColor(hue: CGFloat(Self.clamp(hue)),
                saturation: CGFloat(Self.clamp(saturation)),
                brightness: CGFloat(Self.clamp(brightness)),
                alpha: 1).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(r: Double(red), g: Double(green), b: Double(blue))
    }

    var hsb: (h: Double, s: Double, b: Double) {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
            .getHue(&h, saturation: &s, brightness: &v, alpha: &alpha)
        return (Double(h), Double(s), Double(v))
    }

    /// Human-readable, localized color name used in exercise instructions.
    var localizedName: String {
        let (h, s, v) = hsb
        let key: String
        if v < 0.2 {
            key = "black"
        } else if s < 0.2 {
            key = v > 0.8 ? "white" : "gray"
        } else {
            let degrees = h * 360
            switch degrees {
            case ..<15, 345...: key = "red"
            case ..<45: key = "orange"
            case ..<70: key = "yellow"
            case ..<165: key = "green"
            case ..<200: key = "cyan"
            case ..<260: key = "blue"
            default: key = "magenta"
            }
        }
        return NSLocalizedString("anaglyph.colorName.\(key)", comment: "Color name used to describe anaglyph lens colors")
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

// MARK: - Preset

enum AnaglyphPreset: String, CaseIterable, Identifiable, Codable {
    case redGreen
    case redCyan
    case redBlue
    case custom

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .redGreen: return NSLocalizedString("anaglyph.preset.redGreen", comment: "Red/Green anaglyph preset")
        case .redCyan: return NSLocalizedString("anaglyph.preset.redCyan", comment: "Red/Cyan anaglyph preset")
        case .redBlue: return NSLocalizedString("anaglyph.preset.redBlue", comment: "Red/Blue anaglyph preset")
        case .custom: return NSLocalizedString("anaglyph.preset.custom", comment: "Custom anaglyph preset")
        }
    }

    /// Colors this preset applies; nil for `.custom` (keeps whatever is set).
    var colors: (left: StoredColor, right: StoredColor)? {
        switch self {
        case .redGreen: return (.red, .green)
        case .redCyan: return (.red, .cyan)
        case .redBlue: return (.red, .blue)
        case .custom: return nil
        }
    }
}

// MARK: - Background

enum AnaglyphBackground: String, CaseIterable, Identifiable, Codable {
    case black
    case darkGray

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .black: return .black
        case .darkGray: return Color(white: 0.12)
        }
    }

    var localizedName: String {
        switch self {
        case .black: return NSLocalizedString("anaglyphCal.background.black", comment: "Black background option")
        case .darkGray: return NSLocalizedString("anaglyphCal.background.darkGray", comment: "Dark gray background option")
        }
    }
}

// MARK: - Draft configuration (used by the wizard)

/// Mutable copy of the anaglyph settings. The wizard edits one of these and
/// only writes it back to AppSettings when calibration completes.
struct AnaglyphConfig: Equatable {
    var preset: AnaglyphPreset = .redGreen
    var leftColor: StoredColor = .red
    var rightColor: StoredColor = .green
    var lensSwap: Bool = false
    var background: AnaglyphBackground = .black

    static let defaults = AnaglyphConfig()

    mutating func apply(preset newPreset: AnaglyphPreset) {
        preset = newPreset
        if let colors = newPreset.colors {
            leftColor = colors.left
            rightColor = colors.right
        }
    }

    /// Color shown for the left eye, honoring the lens swap.
    var leftEyeColor: StoredColor {
        get { lensSwap ? rightColor : leftColor }
        set {
            if lensSwap { rightColor = newValue } else { leftColor = newValue }
            preset = .custom
        }
    }

    /// Color shown for the right eye, honoring the lens swap.
    var rightEyeColor: StoredColor {
        get { lensSwap ? leftColor : rightColor }
        set {
            if lensSwap { leftColor = newValue } else { rightColor = newValue }
            preset = .custom
        }
    }
}

// MARK: - Palette

/// Read-only snapshot of the user's anaglyph colors for exercises and future
/// features (e.g. the eye-tracking lab). `left` / `right` are per-eye colors
/// with the lens swap already applied.
struct AnaglyphPalette: Equatable {
    var left: Color
    var right: Color
    var background: Color

    init(left: Color, right: Color, background: Color) {
        self.left = left
        self.right = right
        self.background = background
    }

    init(settings: AppSettings) {
        self.init(left: settings.leftEyeColor,
                  right: settings.rightEyeColor,
                  background: settings.anaglyphBackground.color)
    }
}
