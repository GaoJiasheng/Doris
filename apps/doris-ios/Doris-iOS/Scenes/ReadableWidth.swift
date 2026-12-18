import SwiftUI

extension View {
    /// Keeps a scrolling screen's content in a centred column no wider than
    /// `maxWidth`, for the iPad, where a phone layout stretched to the full
    /// landscape width leaves rows and cards absurdly wide.
    ///
    /// Done with scroll-content margins rather than a frame: the scroll view
    /// itself stays full width, so it still scrolls from the empty sides and
    /// its indicator stays at the screen edge. Narrower than `maxWidth` (any
    /// iPhone) it adds nothing.
    func readableContentWidth(_ maxWidth: CGFloat) -> some View {
        modifier(ReadableContentWidth(maxWidth: maxWidth))
    }
}

private struct ReadableContentWidth: ViewModifier {
    let maxWidth: CGFloat
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, max(0, (width - maxWidth) / 2), for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
