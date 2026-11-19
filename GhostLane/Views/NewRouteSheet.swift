import SwiftUI

/// Bottom sheet: save a run as a new route (a free drive that matched no route, a run stopped away from its
/// destination, or History's "Make a new route from this drive"). Start and destination come from the run's first and
/// last fix; the run becomes the route's first run (its ghost if it counts). The keyboard goes away on Return, on a
/// tap outside the field, on a scroll, and with the keyboard toolbar's Done.
struct NewRouteSheet: View {
    let suggestedName: String
    /// "Drive", "Walk" or "Run" for the copy.
    let noun: String
    /// The other button: "Discard drive" for a free drive, "Keep on <route>" otherwise.
    let declineTitle: String
    /// The explanation under the title; nil uses the after-Stop text.
    var intro: String? = nil
    var onSave: (String) -> Void
    var onDecline: () -> Void

    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Text("Save this \(noun) as a new route?")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(intro ?? "It didn't start and end at any saved route. The new route starts where this \(noun) began and ends where it finished, and this \(noun) becomes its first run, your ghost to beat.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("Route name", text: $name, prompt: Text(suggestedName))
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit { nameFocused = false }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                            .stroke(nameFocused ? Theme.accent : Theme.cardStroke, lineWidth: 1))
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityLabel("Route name")
                        .accessibilityHint("Leave empty to use \(suggestedName)")
                    Button {
                        nameFocused = false
                        onSave(name)
                    } label: {
                        Label("Save route", systemImage: "checkmark")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.onAccent)
                    // Neutral styling on purpose: red is reserved for Police.
                    Button {
                        nameFocused = false
                        onDecline()
                    } label: {
                        Text(declineTitle)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.textSecondary)
                }
                .padding(16)
                // A tap anywhere outside the field (on the background layer) dismisses the keyboard.
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { nameFocused = false })
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { nameFocused = false })
            .ghostChrome(title: "New route")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { nameFocused = false }
                        .accessibilityLabel("Dismiss keyboard")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // A decision is needed (the run has no route yet), so a swipe down does not drop it.
        .interactiveDismissDisabled(true)
        .preferredColorScheme(.dark)
    }
}
