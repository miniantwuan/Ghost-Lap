import SwiftUI

/// Dark "ghost" palette: near-black blue background, pale mint glow, violet accents.
enum Theme {
    static let background = Color(red: 0.04, green: 0.05, blue: 0.08)
    static let card = Color(red: 0.08, green: 0.10, blue: 0.15)
    static let cardStroke = Color.white.opacity(0.15)   // stronger than 0.07 so cards separate in glare
    /// Width of the light outer stroke on the live stats card and the round map buttons.
    static let cardStrokeWidth = CGFloat(DriveControlMetrics.chromeStrokeWidth)
    static let accent = Color(red: 0.49, green: 0.96, blue: 0.88)      // ghost mint — keep in sync with ColorContrast.accent
    /// Dark label on `accent` (same RGB as `background`). Contrast vs mint is 14.81:1 (docs/ui-audit-fixes.md).
    static let onAccent = Color(red: 0.04, green: 0.05, blue: 0.08)
    static let ghost = Color(red: 0.62, green: 0.58, blue: 1.00)       // ghost violet
    static let warning = Color(red: 1.00, green: 0.36, blue: 0.45)     // alert red — Police tag only
    /// Amber for “behind the ghost” and History’s worst run, so that red stays for police (ui-audit P2-8).
    /// Keep in sync with ColorContrast.behind. Contrast vs background is about 11.2:1.
    static let behind = Color(red: 1.00, green: 0.72, blue: 0.22)
    /// Darkened report fill so white text meets WCAG AA. Contrast vs white is 6.32:1 (docs/ui-audit-fixes.md).
    /// Keep in sync with ColorContrast.reportFill.
    static let reportFill = Color(red: 0.72, green: 0.14, blue: 0.20)
    static let good = Color(red: 0.45, green: 0.95, blue: 0.60)
    static let textPrimary = Color.white.opacity(0.94)
    static let textSecondary = Color.white.opacity(0.72)  // ~9.8:1 on background; was 0.58 / ~6.4:1
    /// Chart axis grid — visible against the dark plot (was 8% white).
    static let chartGrid = Color.white.opacity(0.22)

    enum Spacing {
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let medium: CGFloat = 16
        static let large: CGFloat = 24
    }
}

struct GhostCard: ViewModifier {
    var tint: Color = Theme.cardStroke
    var padding: CGFloat = Theme.Spacing.lg

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .stroke(tint, lineWidth: 1)
            )
    }
}

extension View {
    /// Round 44 pt map button: card fill plus the same light stroke (`Theme.cardStroke`, `cardStrokeWidth`) as the
    /// live stats card, so the buttons and the card line up. Used by the More and orientation buttons.
    func mapRoundButtonChrome() -> some View {
        let size = CGFloat(DriveControlMetrics.roundButtonSize)
        return self
            .frame(width: size, height: size)
            .background(Theme.card.opacity(0.94), in: Circle())
            .overlay(Circle().stroke(Theme.cardStroke, lineWidth: Theme.cardStrokeWidth))
            .contentShape(Circle())
    }

    func ghostCard(tint: Color = Theme.cardStroke, padding: CGFloat = Theme.Spacing.lg) -> some View {
        modifier(GhostCard(tint: tint, padding: padding))
    }

    /// Full-screen dark background used by every tab and sheet.
    func ghostScreen() -> some View {
        self
            .background(Theme.background.ignoresSafeArea())
            .scrollContentBackground(.hidden)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    /// Compact inline title plus `ghostScreen`. Every tab and sheet should use this.
    ///
    /// A large navigation title reserves about 100 pt under the status bar even when the
    /// title text does not draw (common here because the bar background is forced visible
    /// and the scroll content background is hidden). That empty band showed up on Drive
    /// (`.large` while idle), Plan, and Routes (default large title).
    func ghostChrome(title: String) -> some View {
        self
            .ghostScreen()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Shared inset-grouped list / form spacing so the first card sits close to an inline title
    /// (rule 6.17(a)). An inset-grouped `List` reserves a default top content margin plus
    /// implicit first-section header height — about 35–50 pt — even when there is no section
    /// header view. That empty band showed up on Routes under the inline title and +.
    /// Bottom content margin for a scrolling TAB ROOT (History, Plan, Routes, Markers, idle Drive): the last row
    /// scrolls fully clear of the tab band with a little room. Not for sheets.
    func tabRootScrollMargin() -> some View {
        contentMargins(.bottom, CGFloat(TabRootScrollMetrics.bottomMargin), for: .scrollContent)
    }

    func ghostList() -> some View {
        self
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .contentMargins(.top, 4, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 0)
    }

    /// Matches list/form rows to `Theme.card` so sheets do not use the system grouped fill.
    func ghostFormRow() -> some View {
        self.listRowBackground(Theme.card)
    }

    /// Top safe-area banner only when `message` is set, so an empty inset cannot leave a strip.
    func optionalTopBanner(_ message: String?, background: Color = Theme.card) -> some View {
        modifier(OptionalTopBanner(message: message, background: background))
    }

    /// Applies a top `safeAreaInset` only when `enabled` is true.
    @ViewBuilder
    func optionalTopInset<Banner: View>(enabled: Bool, @ViewBuilder banner: () -> Banner) -> some View {
        if enabled {
            self.safeAreaInset(edge: .top, spacing: 0, content: banner)
        } else {
            self
        }
    }
}

private struct OptionalTopBanner: ViewModifier {
    let message: String?
    var background: Color

    func body(content: Content) -> some View {
        if let message {
            content.safeAreaInset(edge: .top, spacing: 0) {
                Text(message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(background)
            }
        } else {
            content
        }
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(1.6)
            .foregroundStyle(Theme.textSecondary)
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var color: Color = Theme.textPrimary
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.system(compact ? .body : .title3, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .ghostCard(padding: compact ? Theme.Spacing.md : Theme.Spacing.lg)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var actionEnabled: Bool = true
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(Theme.ghost)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .foregroundStyle(Theme.onAccent)
                .disabled(!actionEnabled)
                .accessibilityLabel(actionTitle)
                .padding(.top, 6)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }
}

/// Little ghost silhouette drawn with a Path (SF Symbols has no ghost glyph).
struct GhostShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        let x = rect.minX
        let y = rect.minY
        // Dome head.
        p.move(to: CGPoint(x: x, y: y + w / 2))
        p.addArc(center: CGPoint(x: x + w / 2, y: y + w / 2),
                 radius: w / 2,
                 startAngle: .degrees(180),
                 endAngle: .degrees(0),
                 clockwise: false)
        // Right side down, then three wavy tails along the bottom.
        p.addLine(to: CGPoint(x: x + w, y: y + h))
        p.addQuadCurve(to: CGPoint(x: x + w * 0.667, y: y + h * 0.88),
                       control: CGPoint(x: x + w * 0.83, y: y + h * 0.78))
        p.addQuadCurve(to: CGPoint(x: x + w * 0.333, y: y + h * 0.88),
                       control: CGPoint(x: x + w * 0.5, y: y + h * 1.0))
        p.addQuadCurve(to: CGPoint(x: x, y: y + h),
                       control: CGPoint(x: x + w * 0.17, y: y + h * 0.78))
        p.closeSubpath()
        return p
    }
}

extension MarkerTag {
    /// SwiftUI color for this tag. Police red is only used for `.police`.
    var color: Color {
        let rgb = tintRGB
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    /// Text on a solid fill of this tag's color (mint Note needs dark text).
    var onColor: Color {
        let rgb = tintRGB
        let luminance = 0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b
        return luminance > 0.55 ? Color(red: 0.07, green: 0.09, blue: 0.10) : Color.white
    }

    /// Fill behind a selected chip or a solid pin/button. Police uses the darkened `Theme.reportFill` so a white
    /// label meets WCAG AA (white on `Theme.warning` is only 2.99:1).
    var solidFill: Color { self == .police ? Theme.reportFill : color }

    /// Glyph/label on `solidFill`. Police is white (6.32:1 on reportFill), never the near-black `Theme.onAccent`.
    var onSolidFill: Color { self == .police ? .white : onColor }
}

/// A round-button glyph centered in a square 44 pt frame with a circular hit shape. The toolbar edit (pencil)
/// button and the Segments add/edit buttons use this one component. (The old label used
/// `frame(minWidth: 44, minHeight: 44)` and a Rectangle contentShape, which let the glyph sit high and right.)
struct ToolbarCircleIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .frame(width: CGFloat(DriveControlMetrics.roundButtonSize),
                   height: CGFloat(DriveControlMetrics.roundButtonSize),
                   alignment: .center)
            .contentShape(Circle())
    }
}
