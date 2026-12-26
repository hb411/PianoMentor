import Foundation

@main struct LibraryNavigationTests {
    static func main() {
        let liszt = ["Liebestraum", "Second Ballade"]
        precondition(LibraryNavigation.next(in: liszt, after: liszt[0]) == liszt[1])
        precondition(LibraryNavigation.next(in: liszt, after: liszt[1]) == nil)
        precondition(LibraryNavigation.next(in: liszt, after: "Bach") == nil)
        precondition(LibraryNavigation.next(in: [String](), after: "Bach") == nil)
        precondition(LibraryNavigation.next(in: ["Z", "A", "B"], after: "Z") == "A")
        precondition(LibraryNavigation.previous(in: liszt, before: liszt[1]) == liszt[0])
        precondition(LibraryNavigation.previous(in: liszt, before: liszt[0]) == nil)
        precondition(LibraryNavigation.previous(in: liszt, before: "Bach") == nil)
        let carols = ["Silent Night", "Joy to the World", "O Holy Night"]
        precondition(LibraryNavigation.collectionOrder(carols + [carols[0]], shuffle: false) == carols)
        for _ in 0..<100 {
            let cycle = LibraryNavigation.collectionOrder(carols, shuffle: true, avoidingFirst: carols[2])
            precondition(cycle.count == carols.count && Set(cycle) == Set(carols))
            precondition(cycle.first != carols[2])
        }
        precondition(LibraryNavigation.collectionOrder([carols[0]], shuffle: true, avoidingFirst: carols[0]) == [carols[0]])
        precondition(LibraryNavigation.collectionOrder([String](), shuffle: true).isEmpty)
        let beats = [0.0, 0.5, 0.5, 1.0, 1.5, 100.0]
        precondition(Array(LibraryNavigation.visibleIndices(beats: beats, groupCount: beats.count, from: 0.5, through: 1.0)) == [1, 2, 3])
        precondition(LibraryNavigation.visibleIndices(beats: beats, groupCount: 2, from: 1, through: 2).isEmpty)
        precondition(LibraryNavigation.visibleIndices(beats: [], groupCount: 0, from: 0, through: 1).isEmpty)
        precondition(LibraryNavigation.nearestIndex(beats: beats, to: 0.75) == 1)
        precondition(LibraryNavigation.nearestIndex(beats: beats, to: 0.9) == 3)
        precondition(LibraryNavigation.nearestIndex(beats: beats, to: 102) == 5)
        precondition(LibraryNavigation.nearestIndex(beats: beats, to: -1) == 0)
        precondition(LibraryNavigation.nearestIndex(beats: [], to: 0) == nil)
        let long = (0..<100000).map { Double($0) / 4 }
        for start in stride(from: 0.0, through: 24990.0, by: 249.5) {
            let range = LibraryNavigation.visibleIndices(beats: long, groupCount: long.count, from: start, through: start + 8)
            precondition(range.count <= 33 && long[range.lowerBound] >= start)
        }
        print("Filtered playback order, shuffle, repeat-cycle and previous-track rules, visible score window and nearest-note regression tests passed")
    }
}

