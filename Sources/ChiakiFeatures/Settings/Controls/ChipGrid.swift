import SwiftUI

/// Lays chips out in as many equal columns as fit at a minimum width, row by row, each row as tall as its
/// tallest chip.
///
/// Unlike a lazy grid it builds every chip, including those scrolled out of sight, so each one is a focus stop a
/// controller can move to. It is for the binding board's short lists, a couple of dozen chips at most.
struct ChipGrid: Layout {
    /// The narrowest a column may be.
    let minimum: CGFloat

    /// The space between columns and between rows.
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // With no width, or an unbounded one when a stack measures how wide it could be, one column is laid out
        let width = proposal.width.flatMap { width in
            width.isFinite
                ? width
                : nil
        } ?? minimum
        let columns = columnCount(in: width)
        let heights = rowHeights(subviews, columns: columns, width: columnWidth(in: width, columns: columns))
        let height = heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columnCount(in: bounds.width)
        let width = columnWidth(in: bounds.width, columns: columns)
        let heights = rowHeights(subviews, columns: columns, width: width)
        var top = bounds.minY
        for (row, height) in heights.enumerated() {
            for column in 0..<columns {
                let index = row * columns + column
                guard index < subviews.count else {
                    break
                }
                let x = bounds.minX + CGFloat(column) * (width + spacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: top),
                    proposal: ProposedViewSize(width: width, height: height)
                )
            }
            top += height + spacing
        }
    }

    /// The number of columns that fit a width, at least one.
    private func columnCount(in width: CGFloat) -> Int {
        max(1, Int((width + spacing) / (minimum + spacing)))
    }

    /// The width of each column when a width is shared between a number of columns.
    private func columnWidth(in width: CGFloat, columns: Int) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// The height of each row: the tallest chip in it at the column width.
    private func rowHeights(_ subviews: Subviews, columns: Int, width: CGFloat) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)].map { subview in
                subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            }.max() ?? 0
        }
    }
}
