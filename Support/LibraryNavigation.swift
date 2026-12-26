import Foundation

// Selection order is the visible filtered list at the moment a piece is opened.
enum LibraryNavigation {
    static func next<Item: Equatable>(in queue: [Item], after current: Item) -> Item? {
        guard let index = queue.firstIndex(of: current), index + 1 < queue.count else { return nil }
        return queue[index + 1]
    }

    static func previous<Item: Equatable>(in queue: [Item], before current: Item) -> Item? {
        guard let index = queue.firstIndex(of: current), index > 0 else { return nil }
        return queue[index - 1]
    }

    // Snapshot the visible order, deduplicate, shuffle without replacement.
    // On a shuffled repeat cycle, avoid playing the just-ended song first again.
    static func collectionOrder<Item: Hashable>(_ items: [Item], shuffle: Bool, avoidingFirst last: Item? = nil) -> [Item] {
        var seen = Set<Item>()
        var queue = items.filter { seen.insert($0).inserted }
        if shuffle {
            queue.shuffle()
            if let last, queue.count > 1, queue.first == last {
                queue.swapAt(0, 1)
            }
        }
        return queue
    }

    // Score beats are monotonic: only inspect the visible window, even for long works.
    private static func bound(_ values: [Double], _ target: Double, upper: Bool = false) -> Int {
        var low = 0, high = values.count
        while low < high {
            let mid = low + (high - low) / 2
            if values[mid] < target || (upper && values[mid] == target) { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    static func visibleIndices(beats: [Double], groupCount: Int, from lower: Double, through upper: Double) -> Range<Int> {
        guard lower <= upper else { return 0..<0 }
        let count = max(0, min(groupCount, beats.count))
        let first = min(count, bound(beats, lower))
        let end = min(count, bound(beats, upper, upper: true))
        return first..<max(first, end)
    }

    static func nearestIndex(beats: [Double], to target: Double) -> Int? {
        guard !beats.isEmpty else { return nil }
        let upper = bound(beats, target)
        if upper == 0 { return 0 }
        if upper == beats.count { return bound(beats, beats[upper - 1]) }
        if target - beats[upper - 1] <= beats[upper] - target {
            return bound(beats, beats[upper - 1])
        }
        return upper
    }
}

