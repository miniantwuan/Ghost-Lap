import Foundation

/// The three modes the user picks by holding the center tab: Drive, Walk/Run, and Track.
///
/// Walk and run are one on-foot mode. Older runs still store `"walk"` or `"run"` on `Drive.activityRaw` (no schema
/// change); both count as Walk/Run everywhere (`ActivityMode.matches`). New on-foot sessions are stored as `"walk"`
/// (`activity.storedRaw`). See docs/modes.md.
///
/// Persisted as `@AppStorage(AppMode.storageKey)` (`ghostlane.appMode`). A missing value falls back to the older
/// `activityMode` key (walk and run both become Walk/Run). Default is Drive. Pure Foundation, unit tested.
enum AppMode: String, CaseIterable, Identifiable, Codable {
    case drive
    case onFoot
    case track

    var id: String { rawValue }

    /// `@AppStorage` key.
    static let storageKey = "ghostlane.appMode"
    /// Pre-merge key (`ActivityMode.storageKey`). Read only when `storageKey` is missing.
    static let legacyStorageKey = ActivityMode.storageKey

    var title: String {
        switch self {
        case .drive: return "Drive"
        case .onFoot: return "Walk/Run"
        case .track: return "Track"
        }
    }

    /// Short label for the center tab item only. "Walk/Run" does not fit the selected
    /// capsule on a 6.1" pill (`TabBarLabelLayout`); the picker and VoiceOver still use `title`.
    var tabTitle: String {
        switch self {
        case .drive: return "Drive"
        case .onFoot: return "Walk"
        case .track: return "Track"
        }
    }

    /// VoiceOver: "Switch to Drive", "Switch to Walk/Run", "Switch to Track".
    var switchActionName: String { "Switch to \(title)" }

    var systemImage: String {
        switch self {
        case .drive: return "car.fill"
        case .onFoot: return "figure.walk"
        case .track: return "flag.checkered"
        }
    }

    /// "drive"/"drives", "walk/run"/"walks/runs", "session"/"sessions".
    func noun(count: Int) -> String {
        let one: String
        switch self {
        case .drive: one = "drive"
        case .onFoot: one = "walk/run"
        case .track: one = "session"
        }
        if count == 1 { return one }
        switch self {
        case .drive: return "drives"
        case .onFoot: return "walks/runs"
        case .track: return "sessions"
        }
    }

    /// First chip on the Drive tab: "Free drive", "Free walk/run", "Free session".
    var freeTitle: String { "Free \(noun(count: 1))" }

    /// The `ActivityMode` used to start a session and to query `ModeFiltering`.
    /// On foot this is always `.walk`, so new runs are stored as `"walk"`. Runs stored as `"run"` still match.
    var activity: ActivityMode {
        switch self {
        case .drive: return .drive
        case .onFoot: return .walk
        case .track: return .track
        }
    }

    init(activity: ActivityMode) {
        if activity.isTrack { self = .track }
        else if activity.isOnFoot { self = .onFoot }
        else { self = .drive }
    }

    /// `raw` is the new key. Empty, unknown or missing falls back to `legacy` (`activityMode`: walk and run →
    /// Walk/Run, unknown → Drive), then Drive.
    static func selected(raw: String?, legacy: String? = nil) -> AppMode {
        if let raw, let mode = AppMode(rawValue: raw) { return mode }
        if let legacy, !legacy.isEmpty {
            return AppMode(activity: ActivityMode.selected(raw: legacy))
        }
        return .drive
    }

    /// Current mode from UserDefaults: the new key if it has been written, otherwise the pre-merge key.
    static func stored(defaults: UserDefaults = .standard) -> AppMode {
        let fresh = defaults.string(forKey: storageKey)
        let legacy = defaults.object(forKey: storageKey) == nil ? defaults.string(forKey: legacyStorageKey) : nil
        return selected(raw: fresh, legacy: legacy)
    }
}

// MARK: - Route ownership (no schema change)

/// Which app mode a saved route belongs to. Routes have no stored mode (no schema change); this is inferred.
///
/// - A track (it has a kart/car layout) is always Track, and only shown in Track mode.
/// - A Walk/Run route with a lap line is always Walk/Run, even before the first walk, and never Track.
/// - Otherwise the route's modes are the modes of its runs (walk and run both count as Walk/Run). A route that has
///   both drive and on-foot runs (possible when routes were shared) is shown in both, and each mode only sees its
///   own runs.
/// - A route with no runs yet (and no lap line) is shown in Drive and Walk/Run. Its first run assigns it.
enum RouteOwnership {
    static func modes(isTrack: Bool, activityRaws: [String?], isWalkLap: Bool = false) -> Set<AppMode> {
        if isTrack { return [.track] }
        if isWalkLap {
            var found = Set(activityRaws.map { AppMode(activity: ActivityMode(raw: $0)) })
            found.remove(.track)
            found.remove(.drive)
            return found.isEmpty ? [.onFoot] : found
        }
        var found = Set(activityRaws.map { AppMode(activity: ActivityMode(raw: $0)) })
        found.remove(.track)
        return found.isEmpty ? [.drive, .onFoot] : found
    }

    static func isVisible(isTrack: Bool, activityRaws: [String?], in mode: AppMode, isWalkLap: Bool = false) -> Bool {
        modes(isTrack: isTrack, activityRaws: activityRaws, isWalkLap: isWalkLap).contains(mode)
    }
}

// MARK: - Picker hit test

/// Which chip a finger is over while sliding across the mode chips (center-tab long-press). Pure, unit tested.
enum ModePickerHitTest {
    /// Extra touch slop around each chip (points).
    static let slop: CGFloat = 6

    /// The mode whose chip frame (plus `slop`) contains `point`, or nil (lifting there cancels).
    static func mode(at point: CGPoint, frames: [AppMode: CGRect]) -> AppMode? {
        AppMode.allCases.first { mode in
            guard let frame = frames[mode], !frame.isNull, !frame.isEmpty else { return false }
            return frame.insetBy(dx: -slop, dy: -slop).contains(point)
        }
    }
}
