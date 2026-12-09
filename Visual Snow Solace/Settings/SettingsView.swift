// SettingsView.swift
// Visual Snow Solace
//
// App settings form with appearance, motion, breathing preset, and about
// sections. All settings persist through AppSettings (UserDefaults-backed).

import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var showResetConfirmation = false
    @State private var showSaveProfile = false

    var body: some View {
        @Bindable var settings = settings

        Form {
            // Appearance section
            Section(NSLocalizedString("settings.appearance", comment: "Appearance section header")) {
                Picker(NSLocalizedString("settings.appearance.theme", comment: "Theme picker label"), selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.localizedName).tag(mode)
                    }
                }
                .accessibilityLabel(NSLocalizedString("settings.appearance.theme.accessibility", comment: "Theme picker accessibility"))
            }

            // Motion section
            Section(NSLocalizedString("settings.motion", comment: "Motion section header")) {
                Toggle(NSLocalizedString("settings.motion.reduceMotion", comment: "Reduce Motion toggle label"), isOn: $settings.reduceMotionOverride)
                    .accessibilityLabel(NSLocalizedString("settings.motion.reduceMotion.accessibility", comment: "Reduce Motion toggle accessibility"))

                Text(NSLocalizedString("settings.motion.description", comment: "Reduce Motion description"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Breathing section
            Section(NSLocalizedString("settings.breathing", comment: "Breathing section header")) {
                Picker(NSLocalizedString("settings.breathing.defaultPreset", comment: "Default Preset picker label"), selection: $settings.defaultBreathingPreset) {
                    ForEach(BreathingPreset.allCases) { preset in
                        Text(preset.localizedName).tag(preset)
                    }
                }
                .accessibilityLabel(NSLocalizedString("settings.breathing.defaultPreset.accessibility", comment: "Default Preset picker accessibility"))
            }

            // Anaglyph glasses section
            Section(NSLocalizedString("settings.anaglyph", comment: "Anaglyph Glasses section header")) {
                Picker(NSLocalizedString("settings.anaglyph.preset", comment: "Anaglyph preset picker label"), selection: $settings.anaglyphPreset) {
                    ForEach(AnaglyphPreset.allCases) { preset in
                        Text(preset.localizedName).tag(preset)
                    }
                }

                Toggle(NSLocalizedString("settings.anaglyph.swap", comment: "Swap lens orientation toggle"), isOn: $settings.anaglyphLensSwap)

                NavigationLink {
                    AnaglyphColorEditorScreen(title: NSLocalizedString("settings.anaglyph.leftColor", comment: "Left-eye color picker label"),
                                              color: Binding(get: { settings.leftEyeStoredColor },
                                                             set: { settings.leftEyeStoredColor = $0 }))
                } label: {
                    AnaglyphColorSummaryRow(title: NSLocalizedString("settings.anaglyph.leftColor", comment: "Left-eye color picker label"),
                                            color: settings.leftEyeStoredColor)
                }

                NavigationLink {
                    AnaglyphColorEditorScreen(title: NSLocalizedString("settings.anaglyph.rightColor", comment: "Right-eye color picker label"),
                                              color: Binding(get: { settings.rightEyeStoredColor },
                                                             set: { settings.rightEyeStoredColor = $0 }))
                } label: {
                    AnaglyphColorSummaryRow(title: NSLocalizedString("settings.anaglyph.rightColor", comment: "Right-eye color picker label"),
                                            color: settings.rightEyeStoredColor)
                }

                NavigationLink {
                    AnaglyphColorEditorScreen(title: NSLocalizedString("settings.anaglyph.background", comment: "Background color row label"),
                                              color: $settings.anaglyphBackground,
                                              showsBackgroundPresets: true)
                } label: {
                    AnaglyphColorSummaryRow(title: NSLocalizedString("settings.anaglyph.background", comment: "Background color row label"),
                                            color: settings.anaglyphBackground)
                }

                AnaglyphBalanceControl(balance: $settings.anaglyphBalance)

                NavigationLink(destination: AnaglyphCalibrationView()) {
                    LabeledContent(NSLocalizedString("settings.anaglyph.calibrate", comment: "Calibrate glasses link"),
                                   value: NSLocalizedString(settings.anaglyphCalibrated ? "settings.anaglyph.calibrated" : "settings.anaglyph.notCalibrated",
                                                            comment: "Calibration status"))
                }

                Button(NSLocalizedString("settings.anaglyph.reset", comment: "Reset glasses settings to defaults"), role: .destructive) {
                    showResetConfirmation = true
                }
            }

            // Saved glasses profiles
            Section {
                ForEach(settings.anaglyphProfiles) { profile in
                    Button {
                        settings.applyAnaglyphProfile(profile)
                    } label: {
                        HStack {
                            Text(profile.name).foregroundStyle(.primary)
                            Spacer()
                            if profile.matches(settings.anaglyphConfig) {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
                .onDelete { settings.deleteAnaglyphProfiles(at: $0) }

                Button(NSLocalizedString("anaglyphProfile.save", comment: "Save current glasses as a profile")) {
                    showSaveProfile = true
                }
            } header: {
                Text(NSLocalizedString("anaglyphProfile.section", comment: "Saved profiles section header"))
            } footer: {
                Text(NSLocalizedString(settings.anaglyphProfiles.isEmpty ? "anaglyphProfile.none" : "anaglyphProfile.footer",
                                       comment: "Saved profiles footer"))
            }

            // About section
            Section(NSLocalizedString("settings.about", comment: "About section header")) {
                LabeledContent(NSLocalizedString("settings.about.version", comment: "Version label"), value: appVersion)
                    .accessibilityLabel(String(format: NSLocalizedString("settings.about.appVersion.accessibility", comment: "App version accessibility"), appVersion))

                Text(NSLocalizedString("settings.about.description", comment: "About section description"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(NSLocalizedString("settings.title", comment: "Settings navigation title"))
        .anaglyphSaveProfileAlert(isPresented: $showSaveProfile)
        .confirmationDialog(NSLocalizedString("settings.anaglyph.reset.confirmTitle", comment: "Reset confirmation title"),
                            isPresented: $showResetConfirmation, titleVisibility: .visible) {
            Button(NSLocalizedString("settings.anaglyph.reset", comment: "Reset glasses settings to defaults"), role: .destructive) {
                settings.resetAnaglyphDefaults()
            }
            Button(NSLocalizedString("anaglyph.cancel", comment: "Cancel"), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("settings.anaglyph.reset.confirmMessage", comment: "Reset confirmation message"))
        }
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
