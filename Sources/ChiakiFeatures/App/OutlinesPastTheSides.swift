import SwiftUI

extension View {
    /// Lets a vertical scroll view or page draw focus outlines a little past its sides, where its full-width rows
    /// put their outlines, while still cutting what scrolls past its top and bottom.
    ///
    /// - Parameter room: How far past each side the outlines may draw.
    /// - Returns: The view, clipped only at its top and bottom.
    func outlinesDrawnPastTheSides(room: CGFloat) -> some View {
        scrollClipDisabled()
            .mask {
                Rectangle()
                    .padding(.horizontal, -room)
            }
    }
}

/// A vertical scroll view inside a page whose controls' grown focus outlines show in full, its first and last
/// row's included, while what scrolls past it never draws over the content above or below.
///
/// The content is padded by `room` above and below, inside what scrolls, and the scroll view reaches the same
/// distance past its place, so the rows sit where they would and the cut falls just outside the outlines. The
/// room is part of the content rather than a scroll inset, so the list rests at its top and revealing the first
/// row leaves it there.
struct OutlineRoomScrollView<Content: View>: View {
    /// How far past a control an outline may draw.
    let room: CGFloat

    /// The scrolled content.
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .padding(.vertical, room)
        }
        .scrollIndicators(.hidden)
        .outlinesDrawnPastTheSides(room: room)
        .padding(.vertical, -room)
    }
}
