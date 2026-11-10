import AppIntents

/// Hands-free police report (Ohio ORC 4511.204(B)(11): voice-operated / hands-free).
///
/// `openAppWhenRun` is true on purpose: Ghost Lane is foreground-only (When In Use location, no background mode)
/// and the store uses complete file protection, so a report needs the app open and the phone unlocked.
/// Siri opens the app, then this calls the same `DriveCoordinator.reportPolice` path as the on-screen button
/// (10 s debounce, 15 s fix age, 2-minute stationary allowance). No parameters, no coordinates in the result.
///
/// When the phone is locked: iOS asks to unlock before opening the app (Face ID or passcode — that is the
/// system unlock, not an in-app tap). After unlock the report runs. If protected data is still unavailable,
/// the spoken result is "Unlock your phone to log a report." and nothing is written (never a silent drop).
struct ReportPoliceIntent: AppIntent {
    static var title: LocalizedStringResource { "Report police in Ghost Lane" }
    static var description: IntentDescription { IntentDescription("Logs a police report at your current spot. The report stays on this phone.") }
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let speech = await DriveCoordinator.shared.performReportPoliceIntent()
        return .result(dialog: IntentDialog(stringLiteral: speech))
    }
}

struct GhostLaneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        [
            AppShortcut(
                intent: ReportPoliceIntent(),
                phrases: [
                    "Report police in \(.applicationName)"
                ],
                shortTitle: "Report police",
                systemImageName: "exclamationmark.shield.fill"
            )
        ]
    }
}
