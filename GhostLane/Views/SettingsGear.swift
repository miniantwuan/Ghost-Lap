import SwiftUI

/// The Settings gear: ONE component for every tab root. It only flips `AppShellModel.showingSettings`; RootView
/// presents the one Settings sheet, so every tab opens the same screen from the same spot (top left, 44 pt).
///
/// On the four navigation-bar tabs it is the leading toolbar item (`settingsGearToolbar()`, the system draws the
/// bar button chrome). Drive hides its navigation bar, so its title row hosts the same button with `chrome: true`
/// (a matching round card), in the same row height and position.
struct SettingsGearButton: View {
    @Environment(AppShellModel.self) private var shell
    var chrome = false

    var body: some View {
        Button {
            shell.showingSettings = true
        } label: {
            if chrome {
                ToolbarCircleIcon(systemName: "gearshape").mapRoundButtonChrome()
            } else {
                ToolbarCircleIcon(systemName: "gearshape")
            }
        }
        .accessibilityLabel("Settings")
        .accessibilityIdentifier(AccessibilityID.settingsButton)
    }
}

extension View {
    /// The Settings gear as the leading navigation-bar item (History, Plan, Markers, Routes).
    func settingsGearToolbar() -> some View {
        toolbar {
            ToolbarItem(placement: .topBarLeading) {
                SettingsGearButton()
            }
        }
    }
}
