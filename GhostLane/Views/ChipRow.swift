import SwiftUI

/// The one horizontal chip row (route chips, marker filters, marker tags). Its content starts and ends `margin` from
/// the row's edges, so the first chip lines up with the cards beside it and the row scrolls edge to edge: nothing is
/// clipped at either end (Markers' All chip was cut on the left and the last chip mid-word on the right).
///
/// `bleed` is how far the parent pads this row horizontally; the row extends back out by that much so it reaches
/// the screen edges. `ci/check-layout.py` fails on any `ScrollView(.horizontal` outside this file.
struct ChipRow<Content: View>: View {
    var margin: CGFloat = CGFloat(ChipRowMetrics.screenMargin)
    var bleed: CGFloat = 0
    var spacing: CGFloat = CGFloat(ChipRowMetrics.spacing)
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) {
                content()
            }
            .padding(.horizontal, margin)
            // Room for the chips' 1 pt strokes so they are not shaved at the top and bottom.
            .padding(.vertical, 2)
        }
        .padding(.horizontal, -bleed)
    }
}
