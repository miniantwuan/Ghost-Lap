import Foundation

/// A user-placed map marker's tag. Police is one tag among several; it is not a separate model.
enum MarkerTag: Equatable, Hashable {
    case police
    case speedTrap
    case hazard
    case pothole
    case construction
    case note
    case custom(String)

    /// Presets a driver can pick without typing, in display order.
    static let presets: [MarkerTag] = [
        .police, .speedTrap, .hazard, .pothole, .construction, .note
    ]

    /// Written to `PoliceSighting.tagRaw`. New Police markers store `"police"`; a `nil` raw
    /// from a V3 row also means Police (`resolve`).
    var storageRaw: String {
        switch self {
        case .police: return "police"
        case .speedTrap: return "speedTrap"
        case .hazard: return "hazard"
        case .pothole: return "pothole"
        case .construction: return "construction"
        case .note: return "note"
        case .custom: return "custom"
        }
    }

    var customLabel: String? {
        if case .custom(let label) = self { return label }
        return nil
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    var displayName: String {
        switch self {
        case .police: return "Police"
        case .speedTrap: return "Speed trap"
        case .hazard: return "Hazard"
        case .pothole: return "Pothole"
        case .construction: return "Construction"
        case .note: return "Note"
        case .custom(let label): return label
        }
    }

    /// SF Symbols that shipped in SF Symbols 5 / iOS 17 (all exist since SF 3 or earlier).
    var systemImage: String {
        switch self {
        case .police: return "exclamationmark.shield.fill"
        case .speedTrap: return "speedometer"
        case .hazard: return "exclamationmark.triangle.fill"
        case .pothole: return "road.lanes"
        case .construction: return "cone.fill"
        case .note: return "note.text"
        case .custom: return "tag.fill"
        }
    }

    /// RGB 0…1. Police red (`Theme.warning`, 1.00, 0.36, 0.45) is used only for `.police`.
    /// Speed trap is a distinct blue, not amber and not police red.
    var tintRGB: (r: Double, g: Double, b: Double) {
        switch self {
        case .police: return (1.00, 0.36, 0.45)
        case .speedTrap: return (0.35, 0.62, 1.00)
        case .hazard: return (1.00, 0.72, 0.22)
        case .pothole: return (0.72, 0.52, 0.32)
        case .construction: return (1.00, 0.55, 0.15)
        case .note: return (0.49, 0.96, 0.88)
        case .custom: return (0.62, 0.58, 1.00)
        }
    }

    /// Patterns worth a spoken heads-up while driving (Police and Speed trap).
    var isDrivingAlert: Bool {
        self == .police || self == .speedTrap
    }

    /// Map a stored `tagRaw` + `customLabel` to a tag. `nil` / empty raw means Police, so
    /// existing V3 rows migrate to Police with their timestamps untouched.
    static func resolve(tagRaw: String?, customLabel: String?) -> MarkerTag {
        let trimmed = (customLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch tagRaw {
        case nil, "", "police": return .police
        case "speedTrap": return .speedTrap
        case "hazard": return .hazard
        case "pothole": return .pothole
        case "construction": return .construction
        case "note": return .note
        case "custom":
            return .custom(sanitizeLabel(trimmed.isEmpty ? "Note" : trimmed))
        default:
            if !trimmed.isEmpty { return .custom(sanitizeLabel(trimmed)) }
            return .custom(sanitizeLabel(tagRaw ?? "Note"))
        }
    }

    static func sanitizeLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Note" }
        if trimmed.count <= 40 { return trimmed }
        let end = trimmed.index(trimmed.startIndex, offsetBy: 40)
        return String(trimmed[..<end])
    }
}

/// Map/list visibility and fade for unpinned markers. Default lifetime is 90 days for every tag,
/// police and speed trap included. After 90 days an unpinned marker is hidden from the Markers
/// map and list and the live Drive map, but it is never auto-deleted: it stays stored on this
/// phone and still counts in recurring patterns and prediction stats (`SightingAnalyzer`).
/// Pinned markers stay visible and never fade. `now` and `lifetime` are injectable for tests.
/// The leftover `inPattern` argument is ignored; pattern membership no longer keeps a marker
/// on the map.
enum MarkerExpiry {
    static let defaultLifetime: TimeInterval = 90 * 24 * 60 * 60
    /// Floor for the visual fade so a nearly-expired marker is still readable.
    static let minimumOpacity: Double = 0.45

    static func isVisible(pinned: Bool, timestamp: Date, now: Date,
                          lifetime: TimeInterval = defaultLifetime,
                          inPattern: Bool = false) -> Bool {
        if pinned { return true }
        _ = inPattern
        return now.timeIntervalSince(timestamp) < lifetime
    }

    /// Unpinned markers at or past the 90-day cutoff. Hidden from maps and lists only;
    /// callers must not delete these rows. They still count in `SightingAnalyzer` patterns.
    static func idsHiddenFromMap(_ records: [SightingRecord], now: Date,
                                 lifetime: TimeInterval = defaultLifetime) -> Set<UUID> {
        Set(records.compactMap { rec in
            isVisible(pinned: rec.isPinned, timestamp: rec.timestamp, now: now,
                      lifetime: lifetime) ? nil : rec.id
        })
    }

    /// 0 = just placed, 1 = at or past expiry. Nil when pinned (no fade).
    static func ageFraction(pinned: Bool, timestamp: Date, now: Date,
                            lifetime: TimeInterval = defaultLifetime,
                            inPattern: Bool = false) -> Double? {
        if pinned { return nil }
        _ = inPattern
        guard lifetime > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(timestamp) / lifetime))
    }

    /// 1 when fresh or pinned, down to `minimumOpacity` at expiry. Cheap to apply as a tint alpha.
    static func opacity(pinned: Bool, timestamp: Date, now: Date,
                        lifetime: TimeInterval = defaultLifetime,
                        inPattern: Bool = false) -> Double {
        guard let fraction = ageFraction(pinned: pinned, timestamp: timestamp, now: now,
                                         lifetime: lifetime, inPattern: inPattern) else {
            return 1
        }
        return 1 - (1 - minimumOpacity) * fraction
    }

    static func expiresAt(pinned: Bool, timestamp: Date,
                          lifetime: TimeInterval = defaultLifetime,
                          inPattern: Bool = false) -> Date? {
        if pinned { return nil }
        _ = inPattern
        return timestamp.addingTimeInterval(lifetime)
    }

    /// "just now", "5 minutes ago", "3 hours ago", "1 day ago", "12 days ago".
    static func ageLabel(timestamp: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(timestamp))
        if seconds < 60 { return "just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago" }
        let hours = Int(seconds / 3600)
        if hours < 24 { return hours == 1 ? "1 hour ago" : "\(hours) hours ago" }
        let days = Int(seconds / 86400)
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    /// VoiceOver: "Police, 3 days ago" or "Police, pinned".
    static func accessibilityLabel(tag: MarkerTag, pinned: Bool, timestamp: Date, now: Date) -> String {
        if pinned { return "\(tag.displayName), pinned" }
        return "\(tag.displayName), \(ageLabel(timestamp: timestamp, now: now))"
    }
}

/// Snapshot of the Markers tab's visible set and recurring patterns. Computed once
/// per data change (or once a minute), not on every View body pass, so a new `Date()`
/// cannot invalidate the presenting tree (30348be, test14).
struct MarkerCatalog: Equatable {
    var now: Date
    var filter: MarkerFilter
    var visibleIDs: [UUID]
    var patterns: [SightingPattern]

    static let empty = MarkerCatalog(now: .distantPast, filter: .all, visibleIDs: [], patterns: [])

    /// Drop seconds so a view clock can tick once a minute without rewriting @State
    /// on every render or every timer fire in the same minute.
    static func coarseNow(_ date: Date, calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return calendar.date(from: comps) ?? date
    }

    /// Visible IDs keep the input order (the Markers query is newest first). Patterns
    /// are computed from *every* record, including ones hidden after 90 days.
    static func make(records: [SightingRecord], filter: MarkerFilter, now: Date,
                     analyzer: SightingAnalyzer = SightingAnalyzer()) -> MarkerCatalog {
        let visibleIDs = records.compactMap { rec -> UUID? in
            guard MarkerExpiry.isVisible(pinned: rec.isPinned, timestamp: rec.timestamp, now: now),
                  filter.matches(rec.tag) else { return nil }
            return rec.id
        }
        return MarkerCatalog(
            now: now,
            filter: filter,
            visibleIDs: visibleIDs,
            patterns: analyzer.patterns(for: records, now: now)
        )
    }
}

/// Pure mapping of a V3 `PoliceSighting` row through the lightweight V4 defaults.
enum MarkerMigration {
    /// `tagRaw` and `customLabel` nil → Police; `isPinned` nil/false → unpinned; timestamp is preserved.
    static func mapping(tagRaw: String?, customLabel: String?, isPinned: Bool?, timestamp: Date)
        -> (tag: MarkerTag, isPinned: Bool, timestamp: Date) {
        (
            tag: MarkerTag.resolve(tagRaw: tagRaw, customLabel: customLabel),
            isPinned: isPinned ?? false,
            timestamp: timestamp
        )
    }
}

/// Last-used tag for the one-tap Drive button. Default is Police (same as the old report button).
enum MarkerPreferences {
    static let tagRawKey = "lastMarkerTagRaw"
    static let customLabelKey = "lastMarkerCustomLabel"

    static func lastTag(defaults: UserDefaults = .standard) -> MarkerTag {
        guard let raw = defaults.string(forKey: tagRawKey) else { return .police }
        return MarkerTag.resolve(tagRaw: raw, customLabel: defaults.string(forKey: customLabelKey))
    }

    static func setLastTag(_ tag: MarkerTag, defaults: UserDefaults = .standard) {
        defaults.set(tag.storageRaw, forKey: tagRawKey)
        defaults.set(tag.customLabel, forKey: customLabelKey)
    }
}

/// Filter chips on the Markers tab, including "All" and "Custom" (any custom label).
enum MarkerFilter: String, CaseIterable, Identifiable, Equatable {
    case all
    case police
    case speedTrap
    case hazard
    case pothole
    case construction
    case note
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .police: return MarkerTag.police.displayName
        case .speedTrap: return MarkerTag.speedTrap.displayName
        case .hazard: return MarkerTag.hazard.displayName
        case .pothole: return MarkerTag.pothole.displayName
        case .construction: return MarkerTag.construction.displayName
        case .note: return MarkerTag.note.displayName
        case .custom: return "Custom"
        }
    }

    func matches(_ tag: MarkerTag) -> Bool {
        switch self {
        case .all: return true
        case .police: return tag == .police
        case .speedTrap: return tag == .speedTrap
        case .hazard: return tag == .hazard
        case .pothole: return tag == .pothole
        case .construction: return tag == .construction
        case .note: return tag == .note
        case .custom: return tag.isCustom
        }
    }
}
