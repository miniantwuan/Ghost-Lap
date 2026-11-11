import Foundation

/// A VoiceOver cue that changes identity every time it should be spoken, even if the words repeat.
struct GhostVoiceOverCue: Equatable {
    var sequence: Int
    var text: String
}

/// Smoothed, distance-aligned live gap versus the ghost. Pure Foundation so Linux tests can drive
/// it with an injectable clock. Output is about 1 Hz; an EMA plus a dead band keep GPS jitter
/// off the overlay, and VoiceOver only fires on a real change.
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

    /// Compare live elapsed time with the ghost's interpolated elapsed time at the same
    /// distance along the route. `now` is the throttle/lookback clock (injectable in tests).
    mutating func update(elapsed: TimeInterval, distanceMeters: Double, now: Date) -> Output {
        guard let profile else {
            return Output(delta: nil, trend: .steady, announcement: nil)
        }
        let mark = min(max(0, distanceMeters), profile.length)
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
    }
}
