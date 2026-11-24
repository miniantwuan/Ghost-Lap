import SwiftUI

/// The first-launch tutorial: `Tutorial.cards` as swipeable pages, with Skip on every card and Next / Get started
/// at the bottom. Shown once (RootView, `Tutorial.seenKey`) and replayable from Settings. It never asks for
/// location; the app's existing permission flow is unchanged.
struct TutorialView: View {
    let onDone: () -> Void
    @State private var page = 0
    /// Set the moment Skip or Get started is pressed, *before* the cover starts to dismiss.
    /// test14 waits for `exists == false` on `AccessibilityID.tutorial`. On 30348be the Skip
    /// tap did dismiss the cover (the screen recording shows the Drive tab), but the identifier
    /// stayed in the accessibility tree long enough for that 5 s wait to time out
    /// (Codemagic 6b05a067c3802e918158ab6a). Clearing it here removes it immediately.
    @State private var finished = false

    private var isLast: Bool { page >= Tutorial.cards.count - 1 }

    private func finish() {
        finished = true
        onDone()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    finish()
                } label: {
                    Text("Skip")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .zIndex(1)
                .accessibilityHint("Exits the tutorial.")
                .accessibilityIdentifier(finished ? "" : AccessibilityID.tutorialSkip)
            }
            .padding(.horizontal, 16)

            TabView(selection: $page) {
                ForEach(Tutorial.cards) { card in
                    cardView(card)
                        .tag(card.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .clipped()
            .onChange(of: page) { _, newPage in
                if Tutorial.cards.indices.contains(newPage) {
                    UIAccessibility.post(notification: .announcement,
                                         argument: Tutorial.pageAnnouncement(for: Tutorial.cards[newPage]))
                }
            }

            Button {
                if isLast { finish() } else { withAnimation { page += 1 } }
            } label: {
                Text(isLast ? "Get started" : "Next")
                    .font(.headline)
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .accessibilityIdentifier(AccessibilityID.tutorialNext)
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityElement(children: finished ? .ignore : .contain)
        .accessibilityIdentifier(finished ? "" : AccessibilityID.tutorial)
        .accessibilityHidden(finished)
    }

    /// Room at the bottom of each page for the TabView page dots, so the card is centered between Skip and the dots.
    private let dotsClearance: CGFloat = 44

    /// One card, vertically centered between Skip and the page dots. Scrolls if large text needs more room (rule 6.17).
    private func cardView(_ card: Tutorial.Card) -> some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: card.systemImage)
                        .font(.system(size: 56, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(height: 80)
                        .accessibilityHidden(true)
                    Text(card.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(card.body)
                        .font(.body)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
                .ghostCard()
                .padding(.horizontal, 16)
                .frame(minHeight: max(0, geo.size.height - dotsClearance), alignment: .center)
                .padding(.bottom, dotsClearance)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Tutorial.accessibilityLabel(for: card))
        .accessibilityIdentifier(AccessibilityID.tutorialCard(card.id))
    }
}
