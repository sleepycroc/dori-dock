import SwiftUI

/// Proposes one constant width to its content, whatever width it is offered itself.
///
/// A lazy stack forgets where its rows are whenever its own width changes, so resizing the window would lose the
/// reader's place. Under this layout the stack never sees the window width. Its rows take their real width from
/// the scroll view with `containerRelativeFrame`, which the stack handles as rows changing size in place.
struct StableWidth: Layout {
    /// Bottom edge of the last row, in the content's coordinates, while that row is displayed.
    ///
    /// A lazy stack can go on reporting an estimated height after it has laid out its last row. The content
    /// ends at that row, so its measured edge wins over a larger estimate.
    var end: CGFloat?

    /// Never drawn at this width: the rows size themselves.
    private static let proposed: CGFloat = 4096

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let content = ProposedViewSize(width: Self.proposed, height: proposal.height)
        let size = subviews.first?.sizeThatFits(content) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: min(size.height, end ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: Self.proposed, height: bounds.height))
    }
}
