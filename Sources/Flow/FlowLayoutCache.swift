import SwiftUI

/// Cache to store certain properties of subviews in the layout (flexibility, spacing preferences, layout priority).
/// Even though it needs to be public (because it's part of the layout protocol conformance),
/// it's considered an internal implementation detail.
public struct FlowLayoutCache {
    @usableFromInline
    struct SubviewCache {
        @usableFromInline
        var priority: Double
        @usableFromInline
        var spacing: ViewSpacing
        @usableFromInline
        var ideal: AxisSize
        @usableFromInline
        var max: AxisSize
        @usableFromInline
        var layoutValues: LayoutValues
        @usableFromInline
        struct LayoutValues {
            @usableFromInline
            var shouldStartInNewLine: Bool
            @usableFromInline
            var flexibility: FlexibilityBehavior

            @inlinable
            init(
                shouldStartInNewLine: Bool,
                flexibility: FlexibilityBehavior
            ) {
                self.shouldStartInNewLine = shouldStartInNewLine
                self.flexibility = flexibility
            }
        }

        /// Whether this subview belongs to the overflow builder, including its separator markers.
        @usableFromInline
        var origin: FlowSubviewOrigin

        /// The subview's structural role, independent of overflow ownership and forced content starts.
        @usableFromInline
        var role: FlowSubviewRole

        @inlinable
        init(_ subview: some FlowSubview, axis: Axis) {
            priority = subview.priority
            spacing = subview.spacing
            ideal = subview.dimensions(.unspecified).size(on: axis)
            max = subview.dimensions(.infinity).size(on: axis)
            layoutValues = LayoutValues(
                shouldStartInNewLine: subview[ShouldStartInNewLineLayoutValueKey.self],
                flexibility: subview[FlexibilityLayoutValueKey.self]
            )
            origin = subview[FlowSubviewOriginLayoutValueKey.self]
            role = subview[FlowSubviewRoleLayoutValueKey.self]
        }
    }

    @usableFromInline
    let subviewsCache: [SubviewCache]

    /// Index of the overflow-indicator subview (the last subview if owned by the overflow builder),
    /// or `nil` when no overflow indicator is present. Computed once during `makeCache`.
    @usableFromInline
    let overflowSubviewIndex: Int?

    /// Structural separator relationships, built only when a subview carries a separator role.
    /// Reused across proposals and measurement/placement passes until the subviews are refreshed.
    @usableFromInline
    let separatorPlan: SeparatorPlan?

    @usableFromInline
    var hasSeparators: Bool { separatorPlan != nil }

    /// The subview carrying the report route. Read its current callback during placement: a
    /// body update can replace the registration while SwiftUI reuses an alignment cache.
    @usableFromInline
    let placementReporterIndex: Int?

    /// Reuse a wrap only for the exact proposal passed to the child views. A child may
    /// respond differently to an unspecified dimension and an explicitly infinite one.
    private var lineBreaking: (proposal: ProposedViewSize, lines: WrappedLines)?

    /// Placement of an unbounded proposal keeps its measured wrap at its natural breadth,
    /// even when SwiftUI probes another size between measurement and placement.
    private var unboundedMeasurement: (proposal: ProposedViewSize, breadth: CGFloat)?

    @inlinable
    init(_ subviews: some FlowSubviews, axis: Axis) {
        let subviewsCache = subviews.map { SubviewCache($0, axis: axis) }
        self.subviewsCache = subviewsCache
        overflowSubviewIndex = subviews.indices.last.flatMap {
            switch subviewsCache[$0].origin {
                case .flowContent: nil
                case .overflowBuilder: $0
            }
        }
        separatorPlan = SeparatorPlan(cachedSubviews: subviewsCache)
        placementReporterIndex = subviews.indices.first { subviews[$0][PlacementReporterKey.self] != nil }
    }

    func cachedLineBreaking(for proposal: ProposedViewSize) -> WrappedLines? {
        lineBreaking?.proposal == proposal ? lineBreaking?.lines : nil
    }

    mutating func cacheLineBreaking(_ lines: WrappedLines, for proposal: ProposedViewSize) {
        lineBreaking = (proposal, lines)
    }

    func measuredBreadth(for proposal: ProposedViewSize) -> CGFloat? {
        unboundedMeasurement?.proposal == proposal ? unboundedMeasurement?.breadth : nil
    }

    mutating func recordUnboundedMeasurement(_ breadth: CGFloat, for proposal: ProposedViewSize, axis: Axis) {
        if !proposal.value(on: axis).isFinite {
            unboundedMeasurement = (proposal, breadth)
        }
    }

    /// Spacing between two subviews: the explicit `itemSpacing` when set, otherwise the distance
    /// between their `ViewSpacing` preferences along `axis`. Shared by ``FlowLayout`` and
    /// ``SeparatorLayout`` to avoid duplicating the same two-line fallback.
    @usableFromInline
    func spacing(from fromIndex: Int, to toIndex: Int, itemSpacing: CGFloat?, axis: Axis) -> CGFloat {
        if let itemSpacing { return itemSpacing }
        return subviewsCache[fromIndex].spacing.distance(to: subviewsCache[toIndex].spacing, along: axis)
    }
}
