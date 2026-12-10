// AppSettings.swift
// Visual Snow Solace
//
// Central settings store for the app. Uses @Observable (Observation framework)
// since the project deployment target is iOS 26.2, well above the iOS 17
// minimum required for @Observable. All preferences persist via UserDefaults.

import SwiftUI

// MARK: - Appearance Mode

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .system: return NSLocalizedString("settings.appearance.system", comment: "System appearance mode")
        case .light: return NSLocalizedString("settings.appearance.light", comment: "Light appearance mode")
        case .dark: return NSLocalizedString("settings.appearance.dark", comment: "Dark appearance mode")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Breathing Preset

struct BreathingPhase {
    let name: String
    let duration: TimeInterval
    let targetScale: CGFloat
}

enum BreathingPreset: String, CaseIterable, Identifiable {
    case box = "Box (4-4-4-4)"
    case fourSevenEight = "4-7-8"
    case paced = "Paced (5-5)"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .box: return NSLocalizedString("appSettings.preset.box", comment: "Box breathing preset name")
        case .fourSevenEight: return NSLocalizedString("appSettings.preset.fourSevenEight", comment: "4-7-8 breathing preset name")
        case .paced: return NSLocalizedString("appSettings.preset.paced", comment: "Paced breathing preset name")
        }
    }

    var phases: [BreathingPhase] {
        switch self {
        case .box:
            return [
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.inhale", comment: "Inhale phase"), duration: 4, targetScale: 1.5),
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.hold", comment: "Hold phase"), duration: 4, targetScale: 1.5),
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.exhale", comment: "Exhale phase"), duration: 4, targetScale: 0.6),
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.hold", comment: "Hold phase"), duration: 4, targetScale: 0.6),
            ]
        case .fourSevenEight:
            return [
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.inhale", comment: "Inhale phase"), duration: 4, targetScale: 1.5),
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.hold", comment: "Hold phase"), duration: 7, targetScale: 1.5),
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.exhale", comment: "Exhale phase"), duration: 8, targetScale: 0.6),
            ]
        case .paced:
            return [
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.inhale", comment: "Inhale phase"), duration: 5, targetScale: 1.5),
                BreathingPhase(name: NSLocalizedString("appSettings.breathing.exhale", comment: "Exhale phase"), duration: 5, targetScale: 0.6),
            ]
        }
    }
}

// MARK: - App Settings

@Observable
class AppSettings {

    var appearance: AppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    var reduceMotionOverride: Bool {
        didSet { UserDefaults.standard.set(reduceMotionOverride, forKey: Keys.reduceMotion) }
    }

    var defaultBreathingPreset: BreathingPreset {
        didSet { UserDefaults.standard.set(defaultBreathingPreset.rawValue, forKey: Keys.breathingPreset) }
    }

    // MARK: Anaglyph glasses

    /// Color for the "left" lens slot (before lens swap is applied).
    var anaglyphLeftColor: StoredColor {
        didSet {
            Self.save(anaglyphLeftColor, forKey: Keys.anaglyphLeft)
            if !isApplyingAnaglyphConfig { anaglyphPreset = .custom }
        }
    }

    /// Color for the "right" lens slot (before lens swap is applied).
    var anaglyphRightColor: StoredColor {
        didSet {
            Self.save(anaglyphRightColor, forKey: Keys.anaglyphRight)
            if !isApplyingAnaglyphConfig { anaglyphPreset = .custom }
        }
    }

    /// Selecting a non-custom preset sets both colors.
    var anaglyphPreset: AnaglyphPreset {
        didSet {
            UserDefaults.standard.set(anaglyphPreset.rawValue, forKey: Keys.anaglyphPreset)
            guard !isApplyingAnaglyphConfig, let colors = anaglyphPreset.colors else { return }
            isApplyingAnaglyphConfig = true
            anaglyphLeftColor = colors.left
            anaglyphRightColor = colors.right
            isApplyingAnaglyphConfig = false
        }
    }

    /// True when the user wears the "left" lens on the right eye.
    var anaglyphLensSwap: Bool {
        didSet { UserDefaults.standard.set(anaglyphLensSwap, forKey: Keys.anaglyphSwap) }
    }

    var anaglyphCalibrated: Bool {
        didSet { UserDefaults.standard.set(anaglyphCalibrated, forKey: Keys.anaglyphCalibrated) }
    }

    /// Exercise background color (migrated from the old black / dark gray choice).
    var anaglyphBackground: StoredColor {
        didSet { Self.save(anaglyphBackground, forKey: Keys.anaglyphBackgroundColor) }
    }

    /// -1...1. Negative dims the left eye's color, positive dims the right's.
    var anaglyphBalance: Double {
        didSet {
            let clamped = min(max(anaglyphBalance, -1), 1)
            // Reassigning inside didSet does not re-trigger it.
            if clamped != anaglyphBalance { anaglyphBalance = clamped }
            UserDefaults.standard.set(clamped, forKey: Keys.anaglyphBalance)
        }
    }

    /// Saved glasses profiles, persisted as a JSON array.
    var anaglyphProfiles: [AnaglyphProfile] {
        didSet {
            if let data = try? JSONEncoder().encode(anaglyphProfiles) {
                UserDefaults.standard.set(data, forKey: Keys.anaglyphProfiles)
            }
        }
    }

    // MARK: Eye Lab

    /// Credit-card physical-scale calibrations: points per millimetre keyed by
    /// `ScreenGeometry.screenKey` (e.g. "393x852"). Keyed per screen because a
    /// foldable has two displays with different densities.
    var eyeLabPointsPerMMByScreen: [String: Double] {
        didSet { UserDefaults.standard.set(eyeLabPointsPerMMByScreen, forKey: Keys.eyeLabPointsPerMM) }
    }

    /// Mirrors the horizontal axis of projected gaze, for devices whose
    /// camera axes turn out to be mirrored.
    var eyeLabFlipHorizontal: Bool {
        didSet { UserDefaults.standard.set(eyeLabFlipHorizontal, forKey: Keys.eyeLabFlipHorizontal) }
    }

    /// Camera mounting rotation (0, 90, 180 or 270°) keyed by screen key:
    /// some displays (e.g. a foldable's inner screen) have the face-tracking
    /// camera rotated relative to the display's "up". Never a fine offset.
    var eyeLabMountingRotationByScreen: [String: Int] {
        didSet { UserDefaults.standard.set(eyeLabMountingRotationByScreen, forKey: Keys.eyeLabMountingRotation) }
    }

    /// User-placed front-camera location in portrait window points, keyed by
    /// screen key. Used ahead of the built-in device table.
    var eyeLabCameraPositionByScreen: [String: Point2] {
        didSet {
            if let data = try? JSONEncoder().encode(eyeLabCameraPositionByScreen) {
                UserDefaults.standard.set(data, forKey: Keys.eyeLabCameraPosition)
            }
        }
    }

    /// How each screen's scale calibration was measured (axis, reference).
    var eyeLabScaleCalibrationByScreen: [String: ScaleCalibrationInfo] {
        didSet {
            if let data = try? JSONEncoder().encode(eyeLabScaleCalibrationByScreen) {
                UserDefaults.standard.set(data, forKey: Keys.eyeLabScaleCalibration)
            }
        }
    }

    /// Everything stored per screen, for the tracking session and geometry.
    var eyeLabScreenSetup: ScreenSetupValues {
        ScreenSetupValues(pointsPerMMByScreen: eyeLabPointsPerMMByScreen,
                          mountingRotationByScreen: eyeLabMountingRotationByScreen,
                          cameraPositionByScreen: eyeLabCameraPositionByScreen,
                          scaleCalibrationByScreen: eyeLabScaleCalibrationByScreen)
    }

    func eyeLabPointsPerMM(forScreenKey key: String) -> Double? {
        eyeLabPointsPerMMByScreen[key]
    }

    func setEyeLabPointsPerMM(_ value: Double?, forScreenKey key: String) {
        eyeLabPointsPerMMByScreen[key] = value
        if value == nil { eyeLabScaleCalibrationByScreen[key] = nil }
    }

    func setEyeLabPointsPerMM(_ value: Double, calibration: ScaleCalibrationInfo, forScreenKey key: String) {
        eyeLabPointsPerMMByScreen[key] = value
        eyeLabScaleCalibrationByScreen[key] = calibration
    }

    func eyeLabMountingRotation(forScreenKey key: String) -> Int? {
        eyeLabMountingRotationByScreen[key]
    }

    /// Stores a mounting rotation, always snapped to a multiple of 90°.
    func setEyeLabMountingRotation(_ degrees: Int?, forScreenKey key: String) {
        eyeLabMountingRotationByScreen[key] = degrees.map(CameraMounting.normalized)
    }

    func eyeLabCameraPosition(forScreenKey key: String) -> Point2? {
        eyeLabCameraPositionByScreen[key]
    }

    func setEyeLabCameraPosition(_ portraitPoint: Point2?, forScreenKey key: String) {
        eyeLabCameraPositionByScreen[key] = portraitPoint
    }

    @ObservationIgnored private var isApplyingAnaglyphConfig = false

    /// Stored color of whichever slot is assigned to the left eye.
    var leftEyeStoredColor: StoredColor {
        get { anaglyphLensSwap ? anaglyphRightColor : anaglyphLeftColor }
        set { if anaglyphLensSwap { anaglyphRightColor = newValue } else { anaglyphLeftColor = newValue } }
    }

    /// Stored color of whichever slot is assigned to the right eye.
    var rightEyeStoredColor: StoredColor {
        get { anaglyphLensSwap ? anaglyphLeftColor : anaglyphRightColor }
        set { if anaglyphLensSwap { anaglyphLeftColor = newValue } else { anaglyphRightColor = newValue } }
    }

    /// Raw (unbalanced) color meant for the left eye, honoring the lens swap.
    /// Exercises should use `anaglyphPalette`, which also applies the balance.
    var leftEyeColor: Color { leftEyeStoredColor.color }

    /// Raw (unbalanced) color meant for the right eye, honoring the lens swap.
    var rightEyeColor: Color { rightEyeStoredColor.color }

    var anaglyphPalette: AnaglyphPalette { AnaglyphPalette(settings: self) }

    /// Snapshot of the anaglyph settings as an editable draft.
    var anaglyphConfig: AnaglyphConfig {
        AnaglyphConfig(preset: anaglyphPreset,
                       leftColor: anaglyphLeftColor,
                       rightColor: anaglyphRightColor,
                       lensSwap: anaglyphLensSwap,
                       background: anaglyphBackground,
                       balance: anaglyphBalance)
    }

    /// Writes a draft back without letting the preset overwrite its colors.
    func applyAnaglyphConfig(_ config: AnaglyphConfig) {
        isApplyingAnaglyphConfig = true
        anaglyphLeftColor = config.leftColor
        anaglyphRightColor = config.rightColor
        anaglyphLensSwap = config.lensSwap
        anaglyphBackground = config.background
        anaglyphBalance = config.balance
        anaglyphPreset = config.preset
        isApplyingAnaglyphConfig = false
    }

    func resetAnaglyphDefaults() {
        applyAnaglyphConfig(.defaults)
        anaglyphCalibrated = false
    }

    /// Saves `config` as a named profile; a profile with the same name
    /// (case-insensitive) is overwritten instead of duplicated.
    func saveAnaglyphProfile(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty
            ? String(format: NSLocalizedString("anaglyphProfile.defaultName", comment: "Default profile name, %d = number"),
                     anaglyphProfiles.count + 1)
            : trimmed
        var profile = AnaglyphProfile(name: finalName, config: anaglyphConfig, calibrated: anaglyphCalibrated)
        if let index = anaglyphProfiles.firstIndex(where: { $0.name.caseInsensitiveCompare(finalName) == .orderedSame }) {
            profile.id = anaglyphProfiles[index].id
            anaglyphProfiles[index] = profile
        } else {
            anaglyphProfiles.append(profile)
        }
    }

    func applyAnaglyphProfile(_ profile: AnaglyphProfile) {
        applyAnaglyphConfig(profile.config)
        anaglyphCalibrated = profile.calibrated
    }

    func deleteAnaglyphProfiles(at offsets: IndexSet) {
        anaglyphProfiles.remove(atOffsets: offsets)
    }

    private static func save(_ color: StoredColor, forKey key: String) {
        if let data = try? JSONEncoder().encode(color) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func load(forKey key: String) -> StoredColor? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(StoredColor.self, from: data)
    }

    init() {
        let defaults = UserDefaults.standard
        self.appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        self.reduceMotionOverride = defaults.bool(forKey: Keys.reduceMotion)
        self.defaultBreathingPreset = BreathingPreset(rawValue: defaults.string(forKey: Keys.breathingPreset) ?? "") ?? .box
        self.anaglyphLeftColor = Self.load(forKey: Keys.anaglyphLeft) ?? .red
        self.anaglyphRightColor = Self.load(forKey: Keys.anaglyphRight) ?? .green
        self.anaglyphPreset = AnaglyphPreset(rawValue: defaults.string(forKey: Keys.anaglyphPreset) ?? "") ?? .redGreen
        self.anaglyphLensSwap = defaults.bool(forKey: Keys.anaglyphSwap)
        self.anaglyphCalibrated = defaults.bool(forKey: Keys.anaglyphCalibrated)
        self.anaglyphBalance = min(max(defaults.double(forKey: Keys.anaglyphBalance), -1), 1)
        self.eyeLabPointsPerMMByScreen = (defaults.dictionary(forKey: Keys.eyeLabPointsPerMM) as? [String: Double]) ?? [:]
        self.eyeLabFlipHorizontal = defaults.bool(forKey: Keys.eyeLabFlipHorizontal)
        self.eyeLabMountingRotationByScreen = (defaults.dictionary(forKey: Keys.eyeLabMountingRotation) as? [String: Int]) ?? [:]
        if let data = defaults.data(forKey: Keys.eyeLabCameraPosition),
           let positions = try? JSONDecoder().decode([String: Point2].self, from: data) {
            self.eyeLabCameraPositionByScreen = positions
        } else {
            self.eyeLabCameraPositionByScreen = [:]
        }
        if let data = defaults.data(forKey: Keys.eyeLabScaleCalibration),
           let infos = try? JSONDecoder().decode([String: ScaleCalibrationInfo].self, from: data) {
            self.eyeLabScaleCalibrationByScreen = infos
        } else {
            self.eyeLabScaleCalibrationByScreen = [:]
        }
        if let data = defaults.data(forKey: Keys.anaglyphProfiles),
           let profiles = try? JSONDecoder().decode([AnaglyphProfile].self, from: data) {
            self.anaglyphProfiles = profiles
        } else {
            self.anaglyphProfiles = []
        }
        // Background: prefer the new StoredColor; otherwise migrate the legacy
        // "black" / "darkGray" string so existing users keep their choice.
        if let color = Self.load(forKey: Keys.anaglyphBackgroundColor) {
            self.anaglyphBackground = color
        } else {
            let legacy = LegacyAnaglyphBackground(rawValue: defaults.string(forKey: Keys.anaglyphBackgroundLegacy) ?? "") ?? .black
            self.anaglyphBackground = legacy.storedColor
            Self.save(legacy.storedColor, forKey: Keys.anaglyphBackgroundColor)
        }
    }

    private enum Keys {
        static let appearance = "appSettings.appearance"
        static let reduceMotion = "appSettings.reduceMotionOverride"
        static let breathingPreset = "appSettings.defaultBreathingPreset"
        static let anaglyphLeft = "appSettings.anaglyphLeftColor"
        static let anaglyphRight = "appSettings.anaglyphRightColor"
        static let anaglyphPreset = "appSettings.anaglyphPreset"
        static let anaglyphSwap = "appSettings.anaglyphLensSwap"
        static let anaglyphCalibrated = "appSettings.anaglyphCalibrated"
        /// Legacy string value ("black" / "darkGray"); read once for migration only.
        static let anaglyphBackgroundLegacy = "appSettings.anaglyphBackground"
        static let anaglyphBackgroundColor = "appSettings.anaglyphBackgroundColor"
        static let anaglyphBalance = "appSettings.anaglyphBalance"
        static let anaglyphProfiles = "appSettings.anaglyphProfiles"
        static let eyeLabPointsPerMM = "appSettings.eyeLabPointsPerMMByScreen"
        static let eyeLabFlipHorizontal = "appSettings.eyeLabFlipHorizontal"
        static let eyeLabMountingRotation = "appSettings.eyeLabMountingRotationByScreen"
        static let eyeLabCameraPosition = "appSettings.eyeLabCameraPositionByScreen"
        static let eyeLabScaleCalibration = "appSettings.eyeLabScaleCalibrationByScreen"
    }
}
