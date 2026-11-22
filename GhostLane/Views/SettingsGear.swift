import SwiftUI

/// The Settings gear: ONE component for every tab root. It only flips `AppShellModel.showingSettings`; RootView
/// presents the one Settings sheet, so every tab opens the same screen from the same spot (top left).
///
/// Every tab root, including Drive, places it as the leading toolbar item (`settingsGearToolbar()`). The system
/// draws the bar button chrome. On iOS 26 a toolbar item can report a 36 pt frame and still have a larger system
/// tap area. Do not switch it to `.buttonStyle(.plain)`: that would drop the glass. Drive no longer hides its
/// navigation bar or draws its own title-row chrome, so the title and the gear match History, Plan, Markers and Routes.
struct SettingsGearButton: View {
    @Environment(AppShellModel.self) private var shell
    /// Unused by the tab roots (they all go through the toolbar). Kept so a future non-toolbar placement can opt in
    /// to the 44 pt chrome circle instead of a plain toolbar item.
    var chrome = false

    var body: some View {
        Button {
            shell.showingSettings = true
        } label: {
            // The iOS 26 glass toolbar was compressing a bare 44 pt icon to ~36 pt (test15 on f0fc916, History).
            // The 44×44 floor and rectangular hit shape live on the LABEL (not outside the Button) so the
            // measured control stays 44 pt; `.fixedSize()` stops the bar shrinking it. The drawn circle is unchanged.
            icon
                .frame(minWidth: CGFloat(DriveControlMetrics.roundButtonSize),
                       minHeight: CGFloat(DriveControlMetrics.roundButtonSize))
                .contentShape(Rectangle())
        }
        .fixedSize()
        .accessibilityLabel("Settings")
        .accessibilityIdentifier(AccessibilityID.settingsButton)
    }

    @ViewBuilder
    private var icon: some View {
        if chrome {
            ToolbarCircleIcon(systemName: "gearshape").mapRoundButtonChrome()
        } else {
            ToolbarCircleIcon(systemName: "gearshape")
        }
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
