// AnaglyphQuickAdjustSheet.swift
// Visual Snow Solace
//
// Compact sheet for re-tuning the glasses at any time. Changes are applied to
// AppSettings live so the exercise behind the sheet updates while the user
// wears the glasses. Cancel restores the values from when the sheet opened.
// Also hosts the shared "save profile" alert used by Settings.

import SwiftUI

struct AnaglyphQuickAdjustSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    /// Called when the user chooses "Full calibration…". The presenter is
    /// responsible for dismissing this sheet and navigating to the wizard.
    var onFullCalibration: () -> Void

    private enum Tab: String, CaseIterable, Identifiable {
        case left, right, background
        var id: String { rawValue }
        var title: String { anaglyphLocalized("anaglyphQuick.tab.\(rawValue)") }
    }

    @State private var tab: Tab = .left
    @State private var snapshot: AnaglyphConfig?
    @State private var snapshotCalibrated = false
    @State private var showSaveProfile = false

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    preview

                    Picker(anaglyphLocalized("anaglyphQuick.tabs"), selection: $tab) {
                        ForEach(Tab.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch tab {
                    case .left:
                        AnaglyphColorEditor(color: Binding(get: { settings.leftEyeStoredColor },
                                                           set: { settings.leftEyeStoredColor = $0 }),
                                            swatchHeight: 48)
                            .id(tab)
                    case .right:
                        AnaglyphColorEditor(color: Binding(get: { settings.rightEyeStoredColor },
                                                           set: { settings.rightEyeStoredColor = $0 }),
                                            swatchHeight: 48)
                            .id(tab)
                    case .background:
                        VStack(alignment: .leading, spacing: 12) {
                            AnaglyphBackgroundPresets(color: $settings.anaglyphBackground)
                            AnaglyphColorEditor(color: $settings.anaglyphBackground, swatchHeight: 48)
                        }
                        .id(tab)
                    }

                    Divider()

                    AnaglyphBalanceControl(balance: $settings.anaglyphBalance, showsNote: false)

                    Toggle(anaglyphLocalized("settings.anaglyph.swap"), isOn: $settings.anaglyphLensSwap)

                    HStack {
                        profilesMenu
                        Spacer()
                        Button(anaglyphLocalized("anaglyphQuick.fullCalibration")) {
                            onFullCalibration()
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(anaglyphLocalized("anaglyphQuick.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(anaglyphLocalized("anaglyph.cancel")) {
                        if let snapshot {
                            settings.applyAnaglyphConfig(snapshot)
                            settings.anaglyphCalibrated = snapshotCalibrated
                        }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(anaglyphLocalized("anaglyphCal.done")) { dismiss() }
                        .bold()
                }
            }
        }
        .anaglyphSaveProfileAlert(isPresented: $showSaveProfile)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .interactiveDismissDisabled()
        .onAppear {
            guard snapshot == nil else { return }
            snapshot = settings.anaglyphConfig
            snapshotCalibrated = settings.anaglyphCalibrated
        }
    }

    /// Balanced left / right shapes on the current background.
    private var preview: some View {
        let palette = settings.anaglyphPalette
        return ZStack {
            RoundedRectangle(cornerRadius: 12).fill(palette.background)
            HStack(spacing: -20) {
                Circle().fill(palette.left).frame(width: 56, height: 56)
                Rectangle().fill(palette.right).frame(width: 56, height: 56)
            }
        }
        .frame(height: 76)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.4), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var profilesMenu: some View {
        Menu {
            ForEach(settings.anaglyphProfiles) { profile in
                Button {
                    settings.applyAnaglyphProfile(profile)
                } label: {
                    if profile.matches(settings.anaglyphConfig) {
                        Label(profile.name, systemImage: "checkmark")
                    } else {
                        Text(profile.name)
                    }
                }
            }
            if !settings.anaglyphProfiles.isEmpty { Divider() }
            Button(anaglyphLocalized("anaglyphProfile.save")) { showSaveProfile = true }
        } label: {
            Label(anaglyphLocalized("anaglyphProfile.menu"), systemImage: "person.crop.rectangle.stack")
        }
    }
}

// MARK: - Save profile alert

private struct AnaglyphSaveProfileAlert: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AppSettings.self) private var settings
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert(anaglyphLocalized("anaglyphProfile.saveTitle"), isPresented: $isPresented) {
            TextField(anaglyphLocalized("anaglyphProfile.namePlaceholder"), text: $name)
            Button(anaglyphLocalized("anaglyphProfile.saveConfirm")) {
                settings.saveAnaglyphProfile(named: name)
                name = ""
            }
            Button(anaglyphLocalized("anaglyph.cancel"), role: .cancel) { name = "" }
        } message: {
            Text(anaglyphLocalized("anaglyphProfile.saveMessage"))
        }
    }
}

extension View {
    /// Alert that asks for a name and saves the current glasses config as a profile.
    func anaglyphSaveProfileAlert(isPresented: Binding<Bool>) -> some View {
        modifier(AnaglyphSaveProfileAlert(isPresented: isPresented))
    }
}
