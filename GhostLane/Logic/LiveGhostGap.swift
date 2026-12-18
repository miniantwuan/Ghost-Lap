import Foundation

/// A VoiceOver cue that changes identity every time it should be spoken, even if the words repeat.
struct GhostVoiceOverCue: Equatable {
    var sequence: Int
    var text: String
}

/// Smoothed live gap versus the ghost: your elapsed time minus the ghost's elapsed time at the same place on the
/// route. Pure Foundation so Linux tests can drive it with an injectable clock. Output is about 1 Hz; an EMA plus a
/// dead band keep GPS jitter off the overlay, and VoiceOver only fires on a real change.
///
/// "The same place" is found by matching your position to the ghost's path (`TrackDistanceProfile.nearestMark`),
/// searching forward from the last match. Before Dec 18 2026 it was the ghost's time at the same distance
/// driven, and the two paths' GPS lengths drift apart by a few percent over a drive (plus any extra start path
/// one of them had), so near the finish the live gap could be 10 s or more away from the recap's
/// "your time minus the ghost's time". Without a position, or off the ghost's road, it carries on from the last
/// match by the distance driven since.
struct LiveGhostGap {
    struct Config: Equatable {
        var outputInterval: TimeInterval = 1.0
        /// Blend toward each new raw sample. 1 means no smoothing (useful in tests).
        var emaAlpha: Double = 0.35
        /// Matches `GhostDeltaStyle` “even” (under half a second).
        var deadBand: TimeInterval = 0.5
        var trendLookback: TimeInterval = 20
        var trendMinLookback: TimeInterval = 10
        var trendMeters: Double = 250
        /// How much the gap must improve or worsen over the lookback before the arrow flips.
        var trendHysteresis: TimeInterval = 2.0
        var announceInterval: TimeInterval = 8
        var announceMagnitude: TimeInterval = 5
        /// Farther than this from the ghost's path, a position does not match it (another road or a GPS jump).
        var maxOffRouteMeters: Double = 100
        /// How far behind the last match a new match may land (GPS error, a slow crawl).
        var matchBackMeters: Double = 100
        /// How far ahead of where you should be a match may land: at least this many meters...
        var matchAheadMeters: Double = 500
        /// ...or this share of the distance driven, if larger (a long GPS gap).
        var matchAheadFraction: Double = 0.25
    }

    enum Trend: Equatable {
        case gaining
        case steady
        case losing

        var spoken: String {
            switch self {
            case .gaining: return "gaining time"
            case .losing: return "losing time"
            case .steady: return "holding steady"
            }
        }
    }

    struct Output: Equatable {
        /// `nil` when there is no ghost path to compare.
        var delta: TimeInterval?
        var trend: Trend
        var announcement: String?
    }

    private struct Sample: Equatable {
        var at: Date
        var distance: Double
        var gap: Double
    }

    private var profile: TrackDistanceProfile?
    private var config: Config
    private var smoothed: Double?
    private var publishedDelta: TimeInterval?
    private var publishedTrend: Trend = .steady
    private var lastPublishAt: Date?
    private var lastAnnounceAt: Date?
    private var lastAnnouncedDelta: TimeInterval?
    private var lastAnnouncedState: GhostDeltaStyle.State?
    private var didSuppressFirstAnnouncement = false
    private var history: [Sample] = []
    /// Meters along the ghost's path of the last position match, and the live distance driven then.
    private var matchedMark: Double?
    private var liveDistanceAtMatch: Double = 0

    init(config: Config = Config()) {
        self.config = config
    }

    var hasGhost: Bool { profile != nil }

    mutating func prepare(ghostPoints: [BreadcrumbPoint]) {
        profile = TrackDistanceProfile.build(ghostPoints)
        resetSmoothing()
    }

    mutating func reset() {
        profile = nil
        resetSmoothing()
    }

    /// Compare live elapsed time with the ghost's interpolated elapsed time at the same place on the route.
    /// - Parameter distanceMeters: the live distance driven so far.
    /// - Parameter position: where you are now. Nil (or off the ghost's road) uses the distance driven since the
    ///   last match instead.
    /// - Parameter now: the throttle/lookback clock (injectable in tests).
    mutating func update(elapsed: TimeInterval, distanceMeters: Double, position: GeoPoint? = nil,
                         now: Date) -> Output {
        guard let profile else {
            return Output(delta: nil, trend: .steady, announcement: nil)
        }
        let mark = ghostMark(in: profile, distanceMeters: distanceMeters, position: position)
        let raw = elapsed - profile.elapsed(atDistance: mark)
        guard raw.isFinite else {
            return Output(delta: publishedDelta, trend: publishedTrend, announcement: nil)
        }

        if let previous = smoothed {
            let alpha = min(max(config.emaAlpha, 0), 1)
            smoothed = alpha * raw + (1 - alpha) * previous
        } else {
            smoothed = raw
        }
        let blended = smoothed ?? raw

        if let lastPublishAt, now.timeIntervalSince(lastPublishAt) < config.outputInterval,
           let publishedDelta {
            return Output(delta: publishedDelta, trend: publishedTrend, announcement: nil)
        }

        let displayed = applyDeadBand(blended)
        let trend = resolveTrend(now: now, distance: distanceMeters, current: blended)
        history.append(Sample(at: now, distance: distanceMeters, gap: blended))
        pruneHistory(now: now)

        lastPublishAt = now
        publishedDelta = displayed
        publishedTrend = trend

        let announcement = resolveAnnouncement(displayed: displayed, trend: trend, now: now)
        return Output(delta: displayed, trend: trend, announcement: announcement)
    }

    /// Meters along the ghost's path where you are now.
    private mutating func ghostMark(in profile: TrackDistanceProfile, distanceMeters: Double,
                                    position: GeoPoint?) -> Double {
        let live = max(0, distanceMeters.isFinite ? distanceMeters : 0)
        let cursor = matchedMark ?? 0
        // Where you would be on the ghost's path by distance alone, carried on from the last match.
        let estimate = matchedMark.map { $0 + max(0, live - liveDistanceAtMatch) } ?? live
        let fallback = min(max(0, estimate), profile.length)
        guard let position else { return fallback }
        let lower = max(0, cursor - config.matchBackMeters)
        let upper = max(estimate, cursor) + max(config.matchAheadMeters, config.matchAheadFraction * live)
        guard let hit = profile.nearestMark(to: position, from: lower, to: upper,
                                            maxOffRoute: config.maxOffRouteMeters) else { return fallback }
        matchedMark = hit
        liveDistanceAtMatch = live
        return hit
    }

    private func applyDeadBand(_ value: Double) -> Double {
        abs(value) < config.deadBand ? 0 : value
    }

    private mutating func resolveTrend(now: Date, distance: Double, current: Double) -> Trend {
        guard let past = lookbackSample(now: now, distance: distance) else { return publishedTrend }
        let change = current - past.gap
        switch publishedTrend {
        case .steady:
            if change <= -config.trendHysteresis { return .gaining }
            if change >= config.trendHysteresis { return .losing }
            return .steady
        case .gaining:
            if change >= config.trendHysteresis { return .losing }
            if change > -config.trendHysteresis / 2 { return .steady }
            return .gaining
        case .losing:
            if change <= -config.trendHysteresis { return .gaining }
            if change < config.trendHysteresis / 2 { return .steady }
            return .losing
        }
    }

    private func lookbackSample(now: Date, distance: Double) -> Sample? {
        let minAge = config.trendMinLookback
        let maxAge = config.trendLookback * 1.75
        let target = now.addingTimeInterval(-config.trendLookback)
        let byTime = history.filter {
            let age = now.timeIntervalSince($0.at)
            return age >= minAge && age <= maxAge
        }
        if let match = byTime.min(by: { abs($0.at.timeIntervalSince(target)) < abs($1.at.timeIntervalSince(target)) }) {
            return match
        }
        let byDistance = history.filter { distance - $0.distance >= config.trendMeters * 0.8 }
        return byDistance.max(by: { $0.at < $1.at })
    }

    private mutating func pruneHistory(now: Date) {
        let cutoff = now.addingTimeInterval(-max(45, config.trendLookback * 2))
        history.removeAll { $0.at < cutoff }
    }

    private mutating func resolveAnnouncement(displayed: TimeInterval, trend: Trend, now: Date) -> String? {
        let state = GhostDeltaStyle.state(displayed)
        if !didSuppressFirstAnnouncement {
            didSuppressFirstAnnouncement = true
            lastAnnounceAt = now
            lastAnnouncedDelta = displayed
            lastAnnouncedState = state
            return nil
        }
        guard let lastAnnounceAt, now.timeIntervalSince(lastAnnounceAt) >= config.announceInterval else {
            return nil
        }
        let switchedSides = (lastAnnouncedState == .ahead && state == .behind)
            || (lastAnnouncedState == .behind && state == .ahead)
        let magnitude = abs(displayed - (lastAnnouncedDelta ?? displayed)) >= config.announceMagnitude
        guard switchedSides || magnitude else { return nil }

        self.lastAnnounceAt = now
        lastAnnouncedDelta = displayed
        lastAnnouncedState = state
        let base = GhostDeltaStyle.spoken(displayed)
        if trend == .steady { return base }
        return "\(base), \(trend.spoken)"
    }

    private mutating func resetSmoothing() {
        smoothed = nil
        publishedDelta = nil
        publishedTrend = .steady
        lastPublishAt = nil
        lastAnnounceAt = nil
        lastAnnouncedDelta = nil
        lastAnnouncedState = nil
        didSuppressFirstAnnouncement = false
        history = []
        matchedMark = nil
        liveDistanceAtMatch = 0
    }
}
