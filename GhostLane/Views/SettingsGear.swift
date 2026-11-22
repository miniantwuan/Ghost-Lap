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
