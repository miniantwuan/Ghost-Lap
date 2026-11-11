import Foundation

/// Weekday vs. weekend. Commutes behave very differently on the two, so the
/// prediction only mixes drives of the same type.
enum DayType: String, Codable {
    case weekday
    case weekend

    static func of(_ date: Date, calendar: Calendar) -> DayType {
        let wd = calendar.component(.weekday, from: date) // 1 = Sunday ... 7 = Saturday
        return (wd == 1 || wd == 7) ? .weekend : .weekday
    }

    var label: String {
        switch self {
        case .weekday: return "weekday"
        case .weekend: return "weekend"
        }
    }
}

enum TimeUtils {
    /// Minutes since local midnight, including a seconds fraction.
    static func minuteOfDay(_ date: Date, calendar: Calendar) -> Double {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(c.hour ?? 0) * 60 + Double(c.minute ?? 0) + Double(c.second ?? 0) / 60
    }

    /// "7:05 AM" for a minute-of-day value. Values >= 1440 wrap around.
    static func clockString(minuteOfDay value: Double) -> String {
        var m = Int(value.rounded()) % 1440
        if m < 0 { m += 1440 }
        let hour24 = m / 60
        let minute = m % 60
        let suffix = hour24 >= 12 ? "PM" : "AM"
        var hour12 = hour24 % 12
        if hour12 == 0 { hour12 = 12 }
        let mm = minute < 10 ? "0\(minute)" : "\(minute)"
        return "\(hour12):\(mm) \(suffix)"
    }

    /// "1h 52m" style duration.
    static func durationString(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        let s = total % 60
        if m > 0 { return s == 0 ? "\(m)m" : "\(m)m \(s)s" }
        return "\(s)s"
    }

    /// "1:52:03" stopwatch style.
    static func stopwatchString(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }

    /// "+1:12" / "-0:45" delta string.
    static func signedDeltaString(_ seconds: TimeInterval) -> String {
        let total = Int(abs(seconds).rounded())
        let m = total / 60
        let s = total % 60
        // Exactly level (rounds to 0:00) has no sign, so the number and the "even with ghost" caption agree.
        let sign = total == 0 ? "" : (seconds < 0 ? "-" : "+")
        let ss = s < 10 ? "0\(s)" : "\(s)"
        return "\(sign)\(m):\(ss)"
    }

    /// Inline nav title for a saved drive, e.g. "Wed, Nov 11 · 6:50–7:35 AM" in en_US.
    /// Date and time pieces come from the locale's formatters, not a hardcoded English pattern.
    static func driveSummaryTitle(departure: Date, arrival: Date,
                                  locale: Locale = .current,
                                  calendar: Calendar = .current) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = locale
        dateFormatter.calendar = calendar
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        let datePart = dateFormatter.string(from: departure)

        let end = arrival < departure ? departure : arrival
        let intervalFormatter = DateIntervalFormatter()
        intervalFormatter.locale = locale
        intervalFormatter.calendar = calendar
        intervalFormatter.timeZone = calendar.timeZone
        intervalFormatter.dateStyle = .none
        intervalFormatter.timeStyle = .short
        let formatted = intervalFormatter.string(from: departure, to: end)
        var timePart = formatted
        timePart = timePart.trimmingCharacters(in: .whitespacesAndNewlines)
        if timePart.isEmpty {
            let timeFormatter = DateFormatter()
            timeFormatter.locale = locale
            timeFormatter.calendar = calendar
            timeFormatter.timeZone = calendar.timeZone
            timeFormatter.dateStyle = .none
            timeFormatter.timeStyle = .short
            timePart = "\(timeFormatter.string(from: departure))–\(timeFormatter.string(from: end))"
        }
        return "\(datePart) · \(timePart)"
    }
}
