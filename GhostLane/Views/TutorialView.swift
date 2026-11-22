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
                Button("Skip") { onDone() }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minWidth: 44, minHeight: 44)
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

    /// One card. Scrolls if large text needs more room, so nothing clips on a 6.1" screen (rule 6.17).
    private func cardView(_ card: Tutorial.Card) -> some View {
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
            .padding(.top, 40)
            .padding(.bottom, 56)  // room for the page dots
            .ghostCard()
            .padding(.horizontal, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.tutorialCard(card.id))
    }
}
