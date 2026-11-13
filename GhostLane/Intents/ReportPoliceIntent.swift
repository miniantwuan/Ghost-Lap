import AppIntents

/// Hands-free police report (Ohio ORC 4511.204(B)(11): voice-operated / hands-free).
///
/// `openAppWhenRun` is true on purpose: Ghost Lane is foreground-only (When In Use location, no background mode)
/// and a marker needs the app open and the phone unlocked (the store is not written while protected data is unavailable).
/// Siri opens the app, then this calls `DriveCoordinator.reportPolice`, which always drops a Police-tag marker
/// (10 s debounce, 15 s fix age, 2-minute stationary allowance). No parameters, no coordinates in the result.
///
/// When the phone is locked: iOS asks to unlock before opening the app (Face ID or passcode — that is the
/// system unlock, not an in-app tap). After unlock the intent runs. If protected data is still unavailable,
/// the spoken result is "Unlock your phone to drop a marker." and nothing is written (never a silent drop).
struct ReportPoliceIntent: AppIntent {
    static var title: LocalizedStringResource { "Report police in Ghost Lap" }
    static var description: IntentDescription { IntentDescription("Drops a Police marker at your current spot. The marker stays on this phone.") }
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let speech = await DriveCoordinator.shared.performReportPoliceIntent()
        return .result(dialog: IntentDialog(stringLiteral: speech))
    }
}

/// Hands-free general marker. The optional `tag` is a Shortcuts parameter (presets only) and is
/// not listed in App Shortcut phrases, which stay simple and always contain `\(.applicationName)`.
/// When the tag is omitted, the last-used tag is used (Police if none), same as the Drive button.
struct DropMarkerIntent: AppIntent {
    static var title: LocalizedStringResource { "Drop a marker in Ghost Lap" }
    static var description: IntentDescription { IntentDescription("Drops a marker at your current spot. The marker stays on this phone.") }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Tag")
    var tag: MarkerTagIntentValue?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let speech = await DriveCoordinator.shared.performDropMarkerIntent(tag: tag?.markerTag)
        return .result(dialog: IntentDialog(stringLiteral: speech))
    }
}

/// Preset tags for the Shortcuts parameter. Custom labels are typed on the Markers tab, not here.
enum MarkerTagIntentValue: String, AppEnum {
    case police
    case speedTrap
    case hazard
    case pothole
    case construction
    case note

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Marker tag" }

    static var caseDisplayRepresentations: [MarkerTagIntentValue: DisplayRepresentation] = [
        .police: "Police",
        .speedTrap: "Speed trap",
        .hazard: "Hazard",
        .pothole: "Pothole",
        .construction: "Construction",
        .note: "Note"
    ]

    var markerTag: MarkerTag {
        switch self {
        case .police: return .police
        case .speedTrap: return .speedTrap
        case .hazard: return .hazard
        case .pothole: return .pothole
        case .construction: return .construction
        case .note: return .note
        }
    }
}

struct GhostLaneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        // Two shortcuts, well under the AppShortcutsProvider limit of ten.
        // Every phrase contains \(.applicationName).
        AppShortcut(
            intent: ReportPoliceIntent(),
            phrases: [
                "Report police in \(.applicationName)"
            ],
            shortTitle: "Report police",
            systemImageName: "exclamationmark.shield.fill"
        )
        AppShortcut(
            intent: DropMarkerIntent(),
            phrases: [
                "Drop a marker in \(.applicationName)",
                "Drop a pin in \(.applicationName)"
            ],
            shortTitle: "Drop a marker",
            systemImageName: "mappin.and.ellipse"
        )
    }
}
