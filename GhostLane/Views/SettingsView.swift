import SwiftUI

/// Settings (gear on every tab): the stored preferences in one place, the tutorial replay, and the Remove Ads,
/// Restore Purchases and Privacy Policy rows (`RemoveAdsSection`). Every value is the same `@AppStorage` key the
/// rest of the app already reads, so a change applies everywhere at once.
/// Ghost Lap has no units preference (distances follow the phone's region), so there is no units row.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppShellModel.self) private var shell
    @Environment(DriveCoordinator.self) private var coordinator
    @AppStorage(AppMode.storageKey) private var modeRaw: String = ""
    @AppStorage(MapOrientation.storageKey) private var mapHeadingUp = false
    @AppStorage(TrackPreferences.speakLapsKey) private var speakLaps = TrackPreferences.speakLapsDefault
    @AppStorage(HistorySort.storageKey) private var sortRaw: String = HistorySort.newest.rawValue
    @AppStorage(MarkerPreferences.tagRawKey) private var lastTagRaw: String = "police"
    @State private var showingTutorial = false

    private var sessionActive: Bool { coordinator.active != nil }
    /// Store and restore are off while a session is being timed (same rule as before).
    private var locked: Bool { !DriveSafety.canEditRoutes(driveActive: sessionActive) }

    private var appMode: Binding<AppMode> {
        Binding(get: { AppMode.selected(raw: modeRaw, legacy: UserDefaults.standard.string(forKey: AppMode.legacyStorageKey)) },
                set: { modeRaw = $0.rawValue })
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Defaults") {
                    Picker("App mode", selection: appMode) {
                        ForEach(AppMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .disabled(sessionActive)
                    .accessibilityHint(sessionActive ? "Mode can't be changed while a session is running." : "")
                    .ghostFormRow()

                    Picker("Map orientation", selection: $mapHeadingUp) {
                        Text("North up").tag(false)
                        Text("Heading up").tag(true)
                    }
                    .ghostFormRow()

                    Picker("History order", selection: $sortRaw) {
                        ForEach(HistorySort.allCases, id: \.self) { sort in
                            Text(sort.title).tag(sort.rawValue)
                        }
                    }
                    .ghostFormRow()

                    Picker("Marker tag", selection: $lastTagRaw) {
                        ForEach(MarkerTag.presets, id: \.storageRaw) { tag in
                            Text(tag.displayName).tag(tag.storageRaw)
                        }
                    }
                    .ghostFormRow()

                }

                Section {
                    Toggle("Speak each lap and the gap to best", isOn: $speakLaps)
                        .tint(Theme.accent)
                        .ghostFormRow()
                } footer: {
                    Text("Only used in Track mode.")
                }

                Section("Help") {
                    Button {
                        showingTutorial = true
                    } label: {
                        Label("Show the tutorial", systemImage: "questionmark.circle")
                            .foregroundStyle(Theme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier(AccessibilityID.settingsTutorialButton)
                    .ghostFormRow()
                }

                RemoveAdsSection(locked: locked)
            }
            .ghostList()
            .accessibilityIdentifier(AccessibilityID.settingsScreen)
            .ghostChrome(title: "Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        // Set the RootView binding directly. `dismiss()` alone can no-op when the
                        // presenting tree is being refreshed, so the Settings sheet stays up
                        // (test15 on Plan in 6b047c9070ca544c405e21b5).
                        shell.showingSettings = false
                        dismiss()
                    }
                }
            }
            .fullScreenCover(isPresented: $showingTutorial) {
                TutorialView { showingTutorial = false }
            }
        }
        .preferredColorScheme(.dark)
    }
}
