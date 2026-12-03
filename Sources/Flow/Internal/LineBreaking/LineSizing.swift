import CoreFoundation

/// Fits and sizes a borrowed range of measured items, keeping their original indices.
/// Balanced wrapping can score uniform growth without constructing a temporary wrapped line.
@usableFromInline
struct LineSizer {
    @usableFromInline let availableSpace: CGFloat

    @inlinable init(availableSpace: CGFloat) { self.availableSpace = availableSpace }

    @inlinable func fits(_ items: ArraySlice<MeasuredItem>) -> Bool {
        remainingSpace(for: items) != nil
    }

    @inlinable func sizes(of items: ArraySlice<MeasuredItem>) -> SizedLine? {
        guard let remainingSpace = remainingSpace(for: items) else { return nil }
        return sizeFittedLine(items, remainingSpace: remainingSpace)
    }

    /// Resolves a candidate already checked by the shared incremental fitter.
    @usableFromInline
    func sizeFittedLine(_ items: ArraySlice<MeasuredItem>, remainingSpace: CGFloat) -> SizedLine {
        var remaining = remainingSpace
        let result = distributeRemainingSpace(in: items, remainingSpace: &remaining)
        return SizedLine(items: result, remainingSpace: remaining)
    }

    /// Scores the same sequential allocations used for placement. Uniform candidates need no order;
    /// mixed candidates reuse their allocation order and scalar storage across growing prefixes.
    fileprivate func metrics(
        of items: ArraySlice<MeasuredItem>,
        remainingSpace: CGFloat,
        workspace: inout LineSizingWorkspace
    ) -> (remainingSpace: CGFloat, squaredGrowth: CGFloat) {
        if remainingSpace > 0, let growth = uniformGrowth(in: items) {
            var distribution = UniformGrowth(growth: growth, count: items.count, remainingSpace: remainingSpace)
            var squaredGrowth: CGFloat = 0
            for item in items {
                let minimum = item.size.lowerBound
                let size = minimum + distribution.nextAllocation()
                let deviation = size - minimum
                squaredGrowth += deviation * deviation
            }
            return (distribution.remainingSpace, squaredGrowth)
        }
        if remainingSpace > 0, workspace.prepare(items) {
            var remaining = remainingSpace
            workspace.resetGrowth(count: items.count)
            forEachAllocation(in: items, order: workspace.order, remainingSpace: &remaining) { index, allocation in
                let minimum = items[index].size.lowerBound
                let deviation = (minimum + allocation) - minimum
                workspace.squaredGrowth[index - items.startIndex] = deviation * deviation
            }
            return (remaining, workspace.squaredGrowth.reduce(0, +))
        }
        let line = sizeFittedLine(items, remainingSpace: remainingSpace)
        let squaredGrowth: CGFloat = zip(items, line.items).sum { input, output in
            let deviation = output.size - input.size.lowerBound
            return deviation * deviation
        }
        return (line.remainingSpace, squaredGrowth)
    }

    @usableFromInline
    func resolvedLine(_ items: ArraySlice<MeasuredItem>) -> WrappedLine {
        sizes(of: items)?.items ?? fallbackLine(items)
    }

    @inlinable
    func fallbackLine(_ items: ArraySlice<MeasuredItem>) -> WrappedLine {
        items.indices.map { index in
            WrappedItem(index: index, size: items[index].size.lowerBound, leadingSpace: index == items.startIndex ? 0 : items[index].spacing)
        }
    }

    @usableFromInline
    func remainingSpace(for items: ArraySlice<MeasuredItem>) -> CGFloat? {
        var fitter = LineFitter(availableSpace: availableSpace)
        for item in items { fitter.append(item) }
        return fitter.remainingSpace
    }

    private func uniformGrowth(in items: ArraySlice<MeasuredItem>) -> CGFloat? {
        guard let first = items.first else { return nil }
        let growth = first.growingPotential
        return items.allSatisfy { $0.priority == first.priority && $0.growingPotential == growth } ? growth : nil
    }

    @usableFromInline
    func distributeRemainingSpace(in items: ArraySlice<MeasuredItem>, remainingSpace: inout CGFloat) -> WrappedLine {
        let startsWithBreak = items.first?.isLineBreakView == true
        var result = items.indices.map { index in
            let clearsSpacing = index == items.startIndex || (index == items.startIndex + 1 && startsWithBreak)
            return WrappedItem(index: index, size: items[index].size.lowerBound, leadingSpace: clearsSpacing ? 0 : items[index].spacing)
        }
        guard remainingSpace > 0, items.contains(where: { $0.growingPotential > 0 }) else { return result }
        if let growth = uniformGrowth(in: items) {
            var distribution = UniformGrowth(growth: growth, count: items.count, remainingSpace: remainingSpace)
            for index in result.indices { result[index].size += distribution.nextAllocation() }
            remainingSpace = distribution.remainingSpace
            return result
        }
        // Preserve the old grouping behavior for unordered values rather than feeding NaNs to
        // a different sorting comparator. Ordinary priorities and growth use one flat index sort.
        if items.contains(where: { $0.priority.isNaN || $0.growingPotential.isNaN }) {
            distributeUnorderedItems(items, into: &result, remainingSpace: &remainingSpace)
            return result
        }
        let order = items.indices.sorted { items[$0].receivesGrowth(before: items[$1]) }
        forEachAllocation(in: items, order: order, remainingSpace: &remainingSpace) { index, allocation in
            result[index - items.startIndex].size += allocation
        }
        return result
    }

    private func forEachAllocation(
        in items: ArraySlice<MeasuredItem>,
        order: [Int],
        remainingSpace: inout CGFloat,
        allocate: (Int, CGFloat) -> Void
    ) {
        var start = 0
        while start < order.count, remainingSpace > 0 {
            let priority = items[order[start]].priority
            var end = start + 1
            while end < order.count, items[order[end]].priority == priority { end += 1 }
            var remainingItemCount = end - start
            for position in start ..< end {
                let index = order[position]
                let allocation = min(items[index].growingPotential, remainingSpace / CGFloat(remainingItemCount))
                allocate(index, allocation)
                remainingSpace -= allocation
                remainingItemCount -= 1
            }
            start = end
        }
    }

    private func distributeUnorderedItems(_ items: ArraySlice<MeasuredItem>, into result: inout WrappedLine, remainingSpace: inout CGFloat) {
        let groups = Dictionary(grouping: items.indices, by: { items[$0].priority })
        for priority in groups.keys.sorted(by: >) where remainingSpace > 0 {
            let indices = groups[priority] ?? []
            let order = indices.sorted { items[$0].growingPotential < items[$1].growingPotential }
            var remainingItemCount = order.count
            for index in order {
                let allocation = min(items[index].growingPotential, remainingSpace / CGFloat(remainingItemCount))
                result[index - items.startIndex].size += allocation
                remainingSpace -= allocation
                remainingItemCount -= 1
            }
        }
    }

    /// Keep division, clamping and subtraction in encounter order in both scoring and placement.
    private struct UniformGrowth {
        let growth: CGFloat
        var count: Int
        var remainingSpace: CGFloat

        mutating func nextAllocation() -> CGFloat {
            let allocation = min(growth, remainingSpace / CGFloat(count))
            remainingSpace -= allocation
            count -= 1
            return allocation
        }
    }
}

@usableFromInline
typealias SizedLine = (items: WrappedLine, remainingSpace: CGFloat)

/// Scores successive prefixes of one suffix. The fit, rigid fast path, and reusable allocation
/// order advance together. An overflowing prefix can still be followed by one that fits.
struct BalancedLineCandidates {
    struct Candidate {
        let end: Int
        let penalties: (space: CGFloat, stretch: CGFloat)?
    }

    private let items: ArraySlice<MeasuredItem>
    private var end: Int
    private let sizer: LineSizer
    private var fitter: LineFitter
    private var rigid = true
    private var workspace = LineSizingWorkspace()

    init(_ items: ArraySlice<MeasuredItem>, availableSpace: CGFloat) {
        self.items = items
        end = items.startIndex
        sizer = LineSizer(availableSpace: availableSpace)
        fitter = LineFitter(availableSpace: availableSpace)
    }

    mutating func next() -> Candidate? {
        guard end < items.endIndex else { return nil }
        let item = items[end]
        // A structural break ends this start position, even when later spacing is negative.
        guard end == items.startIndex || !(item.isLineBreakView || item.shouldStartInNewLine) else { return nil }
        end += 1
        fitter.append(item)
        rigid = rigid && item.growingPotential == 0 && item.size.lowerBound.isFinite
        if let remaining = fitter.remainingSpace {
            if rigid { return Candidate(end: end, penalties: (remaining * remaining, 0)) }
            let metrics = sizer.metrics(of: items[..<end], remainingSpace: remaining, workspace: &workspace)
            return Candidate(end: end, penalties: (metrics.remainingSpace * metrics.remainingSpace, metrics.squaredGrowth))
        }
        let overflow = item.size.lowerBound - sizer.availableSpace
        if end == items.startIndex + 1, overflow > 0 {
            return Candidate(end: end, penalties: (overflow * overflow, 0))
        }
        return Candidate(end: end, penalties: nil)
    }
}

extension MeasuredItem {
    fileprivate func receivesGrowth(before other: MeasuredItem) -> Bool {
        if priority == other.priority { return growingPotential < other.growingPotential }
        return priority > other.priority
    }
}

/// Reuses candidate allocation order and scalar scratch storage for one balanced start position.
/// Extending a candidate inserts only its new indices, rather than sorting every prefix again.
private struct LineSizingWorkspace {
    private(set) var order: [Int] = []
    var squaredGrowth: [CGFloat] = []
    private var preparedEnd: Int?
    private var canReuseOrder = true

    mutating func prepare(_ items: ArraySlice<MeasuredItem>) -> Bool {
        guard canReuseOrder else { return false }
        let firstNewIndex = preparedEnd ?? items.startIndex
        for index in firstNewIndex ..< items.endIndex {
            let item = items[index]
            guard !item.priority.isNaN, !item.growingPotential.isNaN, item.size.lowerBound.isFinite else {
                canReuseOrder = false
                return false
            }
            var lower = 0
            var upper = order.count
            while lower < upper {
                let middle = (lower + upper) / 2
                let other = items[order[middle]]
                if item.receivesGrowth(before: other) { upper = middle } else { lower = middle + 1 }
            }
            order.insert(index, at: lower)
        }
        preparedEnd = items.endIndex
        return true
    }

    mutating func resetGrowth(count: Int) {
        squaredGrowth.removeAll(keepingCapacity: true)
        squaredGrowth.append(contentsOf: repeatElement(0, count: count))
    }
}
