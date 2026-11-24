import Foundation

/// Display helpers for Walk/Run laps: time plus pace per mile (never mph). Pure Foundation, unit tested.
enum WalkLapFormat {
    /// "4:12  18:30 /mi", or just the time when pace is not meaningful.
    static func timeAndPace(duration: Double, meters: Double) -> String {
        let time = LapFormat.time(duration)
        let mps = (duration > 0 && meters > 0) ? meters / duration : nil
        guard let pace = PaceFormat.string(metersPerSecond: mps).nilIfDash else { return time }
        return "\(time)  \(pace)"
    }

    /// Pace only, e.g. "17:06 /mi", or nil when pace is not meaningful.
    static func pace(duration: Double, meters: Double) -> String? {
        let mps = (duration > 0 && meters > 0) ? meters / duration : nil
        return PaceFormat.string(metersPerSecond: mps).nilIfDash
    }

    /// VoiceOver: "4 minutes 12 seconds, 18 minutes 30 seconds per mile".
    static func spoken(duration: Double, meters: Double) -> String {
        let time = LapFormat.spokenTime(duration)
        let mps = (duration > 0 && meters > 0) ? meters / duration : nil
        let pace = PaceFormat.spoken(metersPerSecond: mps)
        return pace == "no pace" ? time : "\(time), \(pace)"
    }

    /// Copy shown when placing a walk/run lap line. The loop is small and phone GPS is only good
    /// to a few meters, so the line should sit in the open.
    static let placeLineNote = "Put the line somewhere open — a sidewalk, a path or a parking lot, not between buildings. Phone GPS is only accurate to a few meters, so a clear crossing works best."
}

private extension String {
    var nilIfDash: String? { self == "—" ? nil : self }
}


/// When a Walk/Run has a lap line, the session is timed by crossings, not by reaching a destination.
/// A manual start/stop always counts (the same rule as a free walk). Destination and loop
/// "stopped early" checks must not run: a building loop is often shorter than the usual 250 m radius.
enum WalkLapPolicy {
    /// True when this session should skip destination / loop completion rules and count a manual stop.
    static func countsOnManualStop(isOnFoot: Bool, hasLapLine: Bool) -> Bool {
        isOnFoot && hasLapLine
    }
}
