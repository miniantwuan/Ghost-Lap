import SwiftUI
import StoreKit

/// Routes tab, last section: Remove Ads ($0.99, non-consumable), Restore Purchases and the Privacy Policy link.
/// Buying and restoring are off while a session is being timed (no tapping through store sheets while driving).
struct RemoveAdsSection: View {
    let locked: Bool
    @Environment(PurchaseStore.self) private var purchases

    var body: some View {
        Section("Ghost Lap") {
            if purchases.adsRemoved {
                Label("Ads removed. Thanks for supporting Ghost Lap.", systemImage: "checkmark.seal.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.good)
                    .fixedSize(horizontal: false, vertical: true)
                    .ghostFormRow()
            } else {
                Button {
                    Task { await purchases.purchase() }
                } label: {
                    HStack {
                        Label("Remove Ads", systemImage: "rectangle.slash")
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        if purchases.isBusy {
                            ProgressView()
                        } else if let price = purchases.product?.displayPrice {
                            Text(price)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .monospacedDigit()
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(locked || purchases.isBusy)
                .accessibilityHint(locked
                                   ? "Not available while a session is being timed"
                                   : "Buys Remove Ads once. Hides every banner in Ghost Lap.")
                .ghostFormRow()
            }

            Button {
                Task { await purchases.restore() }
            } label: {
                Label("Restore Purchases", systemImage: "arrow.clockwise")
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .disabled(locked || purchases.isBusy)
            .accessibilityHint("Restores Remove Ads bought with this Apple Account")
            .ghostFormRow()

            Link(destination: AdConfig.privacyPolicyURL) {
                HStack {
                    Label("Privacy Policy", systemImage: "hand.raised.fill")
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Opens the privacy policy in Safari")
            .ghostFormRow()

            if let message = purchases.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Color.clear)
            }
        }
    }
}
