import Foundation

/// WCAG relative-luminance contrast for the colours we paint in code (docs/ui-audit-fixes.md).
/// sRGB components are 0...1 and must stay in sync with `Theme` in Views/Theme.swift.
enum ColorContrast {
    /// `Theme.accent` — the mint fill on Start drive.
    static let accent = (r: 0.49, g: 0.96, b: 0.88)
    /// `Theme.onAccent` / `Theme.background` — dark label on that mint fill.
    static let onAccent = (r: 0.04, g: 0.05, b: 0.08)
    /// `Theme.reportFill` — flattened, darkened report button.
    static let reportFill = (r: 0.72, g: 0.14, b: 0.20)
    static let white = (r: 1.0, g: 1.0, b: 1.0)
    /// `Theme.background` — near-black blue.
    static let background = (r: 0.04, g: 0.05, b: 0.08)
    /// `Theme.textSecondary` treated as 72% white (matches the Theme opacity).
    static let textSecondary = (r: 0.72, g: 0.72, b: 0.72)
    /// Previous report fill (`Theme.warning`), kept so the before/after ratio is testable.
    static let warning = (r: 1.00, g: 0.36, b: 0.45)
    /// `Theme.behind` — amber for slower-than-ghost / worst, not police red.
    static let behind = (r: 1.00, g: 0.72, b: 0.22)

    static func linearize(_ channel: Double) -> Double {
        if channel <= 0.04045 { return channel / 12.92 }
        let x = (channel + 0.055) / 1.055
        return exp(2.4 * log(x))
    }

    static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    static func ratio(_ a: (r: Double, g: Double, b: Double),
                      _ b: (r: Double, g: Double, b: Double)) -> Double {
        let lighter = max(relativeLuminance(r: a.r, g: a.g, b: a.b),
                          relativeLuminance(r: b.r, g: b.g, b: b.b))
        let darker = min(relativeLuminance(r: a.r, g: a.g, b: a.b),
                         relativeLuminance(r: b.r, g: b.g, b: b.b))
        return (lighter + 0.05) / (darker + 0.05)
    }
}
