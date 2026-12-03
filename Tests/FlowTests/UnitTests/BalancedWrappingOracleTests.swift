import CoreFoundation
import Testing

@testable import Flow

@Suite(.tags(.requirements, .invariant))
struct BalancedWrappingOracleTests {
    @Test func smallRigidLayouts_matchExhaustivePartitions() {
        // Integer, rigid inputs deliberately keep the oracle independent of LineFitter/LineSizer.
        // Enumerate negative gaps, oversized items, manual breaks and forced starts as well as ties.
        let choices: [MeasuredItem] = [
            .init(size: 2 ... 2, spacing: 1),
            .init(size: 7 ... 7, spacing: -2),
            .init(size: 0 ... 0, spacing: 3, isLineBreakView: true),
            .init(size: 3 ... 3, spacing: 0, shouldStartInNewLine: true),
        ]
        for count in 1 ... 5 {
            let combinations = (0 ..< count).reduce(1) { value, _ in value * choices.count }
            for code in 0 ..< combinations {
                var digits = code
                let items = (0 ..< count).map { _ in
                    defer { digits /= choices.count }
                    return choices[digits % choices.count]
                }
                for breadth: CGFloat in [3, 6, 9] {
                    let expected = exhaustiveWrapping(items, breadth: breadth)
                    let actual = KnuthPlassLineBreaker().wrapItemsToLines(items: items, in: breadth)
                    #expect(actual == expected, "count:\(count) case:\(code) breadth:\(breadth)")
                }
            }
        }
    }

    @Test func mixedPriorityLayouts_matchExhaustivePartitions() {
        let items: [MeasuredItem] = [
            .init(size: 2 ... 6, spacing: 1, priority: 2),
            .init(size: 3 ... 5, spacing: 1, priority: 0),
            .init(size: 4 ... 9, spacing: -2, priority: 3),
            .init(size: 1 ... 2, spacing: 0, priority: 1),
            .init(size: 2 ... 8, spacing: 3, priority: 4),
        ]
        for start in items.indices {
            let rotated = Array(items[start...] + items[..<start])
            for breadth in 3 ... 19 {
                let expected = exhaustiveWrapping(rotated, breadth: CGFloat(breadth))
                let actual = KnuthPlassLineBreaker().wrapItemsToLines(items: rotated, in: CGFloat(breadth))
                #expect(actual == expected, "rotation: \(start), breadth: \(breadth)")
            }
        }
    }

    @Test func uniformFlexibleLayouts_minimizeExhaustiveCost() {
        // Exhaust every partition and use the closed-form cost of equal growth limits.
        // This independently checks the buffer-free scorer against the sizes actually placed.
        for count in 1 ... 6 {
            for code in 0 ..< (1 << count) {
                let minima = (0 ..< count).map { CGFloat(code & (1 << $0) == 0 ? 2 : 5) }
                let items = minima.map { MeasuredItem(size: $0 ... ($0 + 3), spacing: 1) }
                for breadth: CGFloat in [3, 6, 12, 20] {
                    let lines = KnuthPlassLineBreaker().wrapItemsToLines(items: items, in: breadth)
                    #expect(lines.flatMap { $0.map(\.index) } == Array(items.indices))
                    let actual: CGFloat = lines.sum { line in
                        let remaining = breadth - line.sum { $0.size + $0.leadingSpace }
                        let stretch: CGFloat = line.sum { item in
                            let growth = item.size - minima[item.index]
                            return growth * growth
                        }
                        return remaining * remaining + stretch + CGFloat(count - line[0].index) * 5
                    }
                    let best = exhaustiveUniformCost(minima: minima, growth: 3, breadth: breadth)
                    #expect(abs(actual - best) < 1e-7, "count:\(count) case:\(code) breadth:\(breadth)")
                }
            }
        }
    }
}

private func exhaustiveUniformCost(minima: [CGFloat], growth: CGFloat, breadth: CGFloat) -> CGFloat {
    var best = CGFloat.infinity
    for mask in 0 ..< (1 << (minima.count - 1)) {
        let starts = [0] + (1 ..< minima.count).filter { mask & (1 << ($0 - 1)) != 0 }
        let ends = Array(starts.dropFirst()) + [minima.count]
        var cost: CGFloat = 0
        for (start, end) in zip(starts, ends) {
            let count = CGFloat(end - start)
            let used = minima[start ..< end].reduce(0, +) + count - 1
            if used > breadth {
                guard end == start + 1 else {
                    cost = .infinity
                    break
                }
                cost += (used - breadth) * (used - breadth)
            } else {
                let allocation = min(growth, (breadth - used) / count)
                let remaining = breadth - used - allocation * count
                cost += remaining * remaining + allocation * allocation * count
            }
            cost += CGFloat(minima.count - start) * 5
        }
        best = min(best, cost)
    }
    return best
}

/// Enumerates every partition; no dynamic programming, production fitting, or production sizing.
/// Uses integer inputs. Each flexible item has a distinct priority, so it can claim its full
/// growth before the next item receives space. Equal-priority growth has a separate oracle.
private func exhaustiveWrapping(_ items: [MeasuredItem], breadth: CGFloat) -> WrappedLines {
    var bestCost = CGFloat.infinity
    var bestStarts: [Int] = []
    var best: WrappedLines = []
    for mask in 0 ..< (1 << (items.count - 1)) {
        let starts = [0] + (1 ..< items.count).filter { mask & (1 << ($0 - 1)) != 0 }
        let ends = Array(starts.dropFirst()) + [items.count]
        var cost: CGFloat = 0
        var lines: WrappedLines = []
        var valid = true
        for (start, end) in zip(starts, ends) {
            let range = start ..< end
            if range.dropFirst().contains(where: { items[$0].isLineBreakView || items[$0].shouldStartInNewLine }) {
                valid = false
                break
            }
            var line = range.map { index in
                let clearsSpacing = index == start || (index == start + 1 && items[start].isLineBreakView)
                return WrappedItem(index: index, size: items[index].size.lowerBound, leadingSpace: clearsSpacing ? 0 : items[index].spacing)
            }
            let used = line.reduce(CGFloat.zero) { $0 + $1.size + $1.leadingSpace }
            if used > breadth && range.count > 1 {
                valid = false
                break
            }
            var remaining = breadth - used
            let flexible = line.indices.filter { items[line[$0].index].size.upperBound > line[$0].size }
            for position in flexible.sorted(by: { items[line[$0].index].priority > items[line[$1].index].priority }) where remaining > 0 {
                let growth = min(remaining, items[line[position].index].size.upperBound - line[position].size)
                line[position].size += growth
                remaining -= growth
                cost += growth * growth
            }
            cost += remaining * remaining + CGFloat(items.count - start) * 5
            lines.append(line)
        }
        // Equal-cost solutions choose the latest final break, then the latest preceding break.
        let laterBreaks = bestStarts.reversed().lexicographicallyPrecedes(starts.reversed())
        if valid && (cost < bestCost || (cost == bestCost && laterBreaks)) {
            bestCost = cost
            bestStarts = starts
            best = lines
        }
    }
    return best
}
