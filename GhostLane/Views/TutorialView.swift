import SwiftUI

/// The first-launch tutorial: `Tutorial.cards` as swipeable pages, with Skip on every card and Next / Get started
/// at the bottom. Shown once (RootView, `Tutorial.seenKey`) and replayable from Settings. It never asks for
/// location; the app's existing permission flow is unchanged.
struct TutorialView: View {
    let onDone: () -> Void
    @State private var page = 0

    private var isLast: Bool { page >= Tutorial.cards.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    onDone()
                } label: {
                    Text("Skip")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityHint("Exits the tutorial.")
                .accessibilityIdentifier(AccessibilityID.tutorialSkip)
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
            .onChange(of: page) { _, newPage in
                if Tutorial.cards.indices.contains(newPage) {
                    UIAccessibility.post(notification: .announcement,
                                         argument: Tutorial.pageAnnouncement(for: Tutorial.cards[newPage]))
                }
            }

            Button {
                if isLast { onDone() } else { withAnimation { page += 1 } }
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.tutorial)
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
