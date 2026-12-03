import SwiftUI
import Testing

@testable import Flow

@Suite(.tags(.snapshot))
struct SeparatorSnapshots {
    /// Item separators sit in the gaps between items on the same line (B between A and C).
    @Test func itemSeparator_onOneLine() {
        let sut: FlowLayout = .horizontal(horizontalSpacing: 1, verticalSpacing: 0)
        let separator = TestSubview(size: 1 × 1)
        separator[FlowSubviewRoleLayoutValueKey.self] = .itemSeparator
        let result = sut.layout([3 × 1, separator, 3 × 1], in: 10 × 2)
        assertLayoutRendering(result) {
            """
            +----------+
            |AAA B CCC |
            |          |
            +----------+
            """
        }
    }

    /// When the gap wraps, the pooled divider (C) becomes its own full-width line between rows.
    @Test func lineSeparator_betweenRows() {
        let sut: FlowLayout = .horizontal(horizontalSpacing: 0, verticalSpacing: 0)
        let separator = (0 × 1) ... (inf × 1)
        separator[FlowSubviewRoleLayoutValueKey.self] = .pooledLineSeparator(0)
        let result = sut.layout([3 × 1, 3 × 1, separator], in: 3 × 3)
        assertLayoutRendering(result) {
            """
            +---+
            |AAA|
            |CCC|
            |BBB|
            +---+
            """
        }
    }

    /// With both configured, a gap on one line draws the item separator (B) and hides the line
    /// separator (D, parked off-canvas); C is the second item.
    @Test func itemSeparatorWins_whenItemsShareALine() {
        let sut: FlowLayout = .horizontal(horizontalSpacing: 0, verticalSpacing: 0)
        let itemSeparator = TestSubview(size: 1 × 1)
        itemSeparator[FlowSubviewRoleLayoutValueKey.self] = .itemSeparator
        let lineSep = (0 × 1) ... (inf × 1)
        lineSep[FlowSubviewRoleLayoutValueKey.self] = .pooledLineSeparator(0)
        let result = sut.layout([3 × 1, itemSeparator, 3 × 1, lineSep], in: 8 × 2)
        assertLayoutRendering(result) {
            """
            +--------+
            |AAABCCC |
            |        |
            +--------+
            """
        }
    }
}
