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
    static let black = StoredColor(r: 0, g: 0, b: 0)
    static let darkGray = StoredColor(r: 0.12, g: 0.12, b: 0.12)
    static let white = StoredColor(r: 1, g: 1, b: 1)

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

    /// Builds a color from HSB in the 0...1 range (hue 1.0 wraps to red).
    /// Pure math (no UIKit) so HSB -> RGB -> HSB round-trips without drift.
    init(hue: Double, saturation: Double, brightness: Double) {
        let h = Self.clamp(hue) * 6
        let s = Self.clamp(saturation)
        let v = Self.clamp(brightness)
        let i = floor(h)
        let f = h - i
        let p = v * (1 - s)
        let q = v * (1 - s * f)
        let t = v * (1 - s * (1 - f))
        switch Int(i) % 6 {
        case 0: self.init(r: v, g: t, b: p)
        case 1: self.init(r: q, g: v, b: p)
        case 2: self.init(r: p, g: v, b: t)
        case 3: self.init(r: p, g: q, b: v)
        case 4: self.init(r: t, g: p, b: v)
        default: self.init(r: v, g: p, b: q)
        }
    }

    /// Parses "#RRGGBB", "RRGGBB", "#RGB" or "RGB". Returns nil when invalid.
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6, text.allSatisfy({ $0.isHexDigit }),
              let value = UInt32(text, radix: 16) else { return nil }
        self.init(r: Double((value >> 16) & 0xFF) / 255,
                  g: Double((value >> 8) & 0xFF) / 255,
                  b: Double(value & 0xFF) / 255)
    }

    /// Uppercase "#RRGGBB".
    var hexString: String {
        String(format: "#%02X%02X%02X",
               Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    /// Derived HSB (each 0...1). Hue is 0 when undefined (gray / black).
    var hsb: (h: Double, s: Double, b: Double) {
        let mx = max(r, g, b)
        let mn = min(r, g, b)
        let d = mx - mn
        let v = mx
        let s = mx == 0 ? 0 : d / mx
        guard d > 0 else { return (0, s, v) }
        var h: Double
        if mx == r {
            h = (g - b) / d
            if h < 0 { h += 6 }
        } else if mx == g {
            h = 2 + (b - r) / d
        } else {
            h = 4 + (r - g) / d
        }
        return (h / 6, s, v)
    }

    /// Approximate perceived lightness, 0...1.
    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    /// True when dark content reads better on top of this color.
    var isLight: Bool { luminance > 0.55 }

    /// RGB multiplied by `factor` (clamped); used for brightness balancing.
    func scaled(by factor: Double) -> StoredColor {
        StoredColor(r: r * factor, g: g * factor, b: b * factor, a: a)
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

// MARK: - Legacy background

/// The original two-choice background setting. Only used to migrate the value
/// saved under "appSettings.anaglyphBackground" to a `StoredColor`.
enum LegacyAnaglyphBackground: String {
    case black
    case darkGray

    var storedColor: StoredColor {
        switch self {
        case .black: return .black
        case .darkGray: return .darkGray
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
    var background: StoredColor = .black
    /// -1...1. Negative dims the left eye's color, positive the right eye's.
    var balance: Double = 0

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
/// with the lens swap AND the brightness balance already applied.
struct AnaglyphPalette: Equatable {
    var left: Color
    var right: Color
    var background: Color

    /// Strongest dimming (at balance = +/-1) as a fraction of the color.
    static let maxDimming = 0.9

    init(left: Color, right: Color, background: Color) {
        self.left = left
        self.right = right
        self.background = background
    }

    /// `left` / `right` are the per-eye colors (swap already applied).
    init(left: StoredColor, right: StoredColor, background: StoredColor, balance: Double) {
        let b = min(max(balance, -1), 1)
        let factor = 1 - Self.maxDimming * abs(b)
        self.init(left: (b < 0 ? left.scaled(by: factor) : left).color,
                  right: (b > 0 ? right.scaled(by: factor) : right).color,
                  background: background.color)
    }

    init(settings: AppSettings) {
        self.init(config: settings.anaglyphConfig)
    }

    init(config: AnaglyphConfig) {
        self.init(left: config.leftEyeColor,
                  right: config.rightEyeColor,
                  background: config.background,
                  balance: config.balance)
    }
}

// MARK: - Saved profiles

/// A named snapshot of the glasses configuration. Stored as a JSON array in
/// UserDefaults.
struct AnaglyphProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var preset: AnaglyphPreset
    var leftColor: StoredColor
    var rightColor: StoredColor
    var lensSwap: Bool
    var balance: Double
    var background: StoredColor
    var calibrated: Bool

    init(name: String, config: AnaglyphConfig, calibrated: Bool) {
        self.name = name
        self.preset = config.preset
        self.leftColor = config.leftColor
        self.rightColor = config.rightColor
        self.lensSwap = config.lensSwap
        self.balance = config.balance
        self.background = config.background
        self.calibrated = calibrated
    }

    var config: AnaglyphConfig {
        AnaglyphConfig(preset: preset, leftColor: leftColor, rightColor: rightColor,
                       lensSwap: lensSwap, background: background, balance: balance)
    }

    /// True when `config` has the same colors, swap, balance and background.
    func matches(_ other: AnaglyphConfig) -> Bool {
        leftColor == other.leftColor && rightColor == other.rightColor
            && lensSwap == other.lensSwap && balance == other.balance
            && background == other.background
    }
}

// MARK: - Localization helper

/// Shorthand for the anaglyph-related localized strings.
func anaglyphLocalized(_ key: String) -> String {
    NSLocalizedString(key, comment: "Anaglyph glasses UI string")
}
