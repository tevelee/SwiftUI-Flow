import SwiftUI
import Testing

@testable import Flow

@Suite(.tags(.requirements, .regression))
struct FlowCacheRequirementTests {
    @Test(arguments: [false, true])
    func overlappingItems_wrapForTheRequestedBreadthRegardlessOfEarlierProbes(vertical: Bool) {
        let axis: Axis = vertical ? .vertical : .horizontal
        let layout: FlowLayout =
            vertical ? .vertical(horizontalSpacing: 0, verticalSpacing: -5) : .horizontal(horizontalSpacing: -5, verticalSpacing: 0)
        func size(_ breadth: CGFloat, _ depth: CGFloat) -> CGSize {
            CGSize(size: AxisSize(breadth: breadth, depth: depth), axis: axis)
        }
        func point(_ breadth: CGFloat, _ depth: CGFloat) -> CGPoint {
            CGPoint(size: AxisSize(breadth: breadth, depth: depth), axis: axis)
        }
        let subviews = [10, 10, 1].map { TestSubview(size: size(CGFloat($0), 10)) }
        let natural = ProposedViewSize(width: vertical ? 20 : nil, height: vertical ? nil : 20)
        let bounded = ProposedViewSize(size(11, 20))
        var cache = layout.makeCache(subviews)

        // The middle item extends past 11 before the negative final gap pulls the end back to 11.
        #expect(layout.sizeThatFits(proposal: natural, subviews: subviews, cache: &cache) == size(11, 10))
        #expect(layout.sizeThatFits(proposal: bounded, subviews: subviews, cache: &cache) == size(10, 20))
        let bounds = CGRect(origin: .zero, size: size(11, 10))
        for proposal in [natural, bounded, natural] {
            layout.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
            let positions = subviews.map { $0.placement?.position }
            let expected = proposal == natural ? [point(0, 0), point(5, 0), point(10, 0)] : [point(0, 0), point(0, 10), point(5, 10)]
            #expect(positions == expected)
        }
    }

    @Test(arguments: [false, true])
    func unspecifiedAndInfiniteDepth_haveIndependentMeasurements(vertical: Bool) {
        let axis: Axis = vertical ? .vertical : .horizontal
        let subviews: [TestSubview] = (0 ..< 2).map { _ in DepthSensitiveSubview(axis: axis).flexibility(.minimum) }
        let layout: FlowLayout = vertical ? .vertical(horizontalSpacing: 0, verticalSpacing: 0) : .horizontal(horizontalSpacing: 0, verticalSpacing: 0)
        var cache = layout.makeCache(subviews)
        for depth: CGFloat? in [nil, .infinity, nil] {
            let proposal = ProposedViewSize(width: vertical ? depth : 15, height: vertical ? 15 : depth)
            let size = layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
            #expect(size == CGSize(size: AxisSize(breadth: 10, depth: depth == nil ? 10 : 20), axis: axis))
            let unbounded = ProposedViewSize(width: vertical ? depth : nil, height: vertical ? nil : depth)
            let bounds = CGRect(origin: .zero, size: CGSize(size: AxisSize(breadth: 15, depth: 20), axis: axis))
            layout.placeSubviews(in: bounds, proposal: unbounded, subviews: subviews, cache: &cache)
            let expected = depth == nil ? AxisSize(breadth: 5, depth: 0) : AxisSize(breadth: 0, depth: 10)
            #expect(subviews[1].placement?.position == CGPoint(size: expected, axis: axis))
        }
    }

    @Test(arguments: [false, true], [false, true])
    func crossAxisResize_rewrapsAspectRatioContent(vertical: Bool, evenly: Bool) {
        let subviews: [TestSubview] = (0 ..< 2).map { _ in SquareSubview(minSize: .zero, idealSize: 20 × 20, maxSize: 20 × 20) }
        subviews.forEach { $0[FlexibilityLayoutValueKey.self] = .minimum }
        let layout = FlowLayout(
            axis: vertical ? .vertical : .horizontal,
            itemSpacing: 0,
            lineSpacing: 0,
            distributeItemsEvenly: evenly,
            alignmentOnBreadth: { _ in 0 },
            alignmentOnDepth: { _ in 0 }
        )
        var cache = layout.makeCache(subviews)

        // With unchanged breadth, deeper squares require two lines instead of one.
        // Resize back as well: keeping the previous line partition would leave a stale wrap.
        for depth: CGFloat in [5, 10, 5] {
            let proposal = ProposedViewSize(width: vertical ? depth : 15, height: vertical ? 15 : depth)
            let size = layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
            layout.placeSubviews(in: CGRect(origin: .zero, size: size), proposal: proposal, subviews: subviews, cache: &cache)

            let wraps = depth == 10
            let totalDepth: CGFloat = wraps ? 20 : 5
            #expect(size == CGSize(width: vertical ? totalDepth : 10, height: vertical ? 10 : totalDepth))
            let second = wraps ? CGPoint(x: 0, y: 10) : CGPoint(x: 5, y: 0)
            expectPlacements(
                subviews,
                [
                    .init(position: (0, 0), size: CGSize(width: depth, height: depth)),
                    .init(position: vertical ? (second.y, second.x) : (second.x, second.y), size: CGSize(width: depth, height: depth)),
                ]
            )
        }
    }
}

private final class DepthSensitiveSubview: TestSubview {
    let axis: Axis

    init(axis: Axis) {
        self.axis = axis
        let ideal = CGSize(size: AxisSize(breadth: 20, depth: 10), axis: axis)
        super.init(minSize: .zero, idealSize: ideal, maxSize: ideal)
    }

    override func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        if proposal.value(on: axis) == 15 {
            let depth = axis == .horizontal ? proposal.height : proposal.width
            return CGSize(size: AxisSize(breadth: depth == nil ? 5 : 10, depth: 10), axis: axis)
        }
        return super.sizeThatFits(proposal)
    }
}

/// Models square content whose fitted breadth depends on the proposed cross-axis extent.
private final class SquareSubview: TestSubview {
    override func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        let side = min(20, min(proposal.width ?? 20, proposal.height ?? 20))
        return CGSize(width: side, height: side)
    }
}
