import Testing
@testable import SciaCore

struct TimelineTextPrefetchTests {
    @Test func ordinaryScrollKeepsAdjacentPreparation() {
        let older = TimelineTextPrefetch.indices(visible: 40...44, previous: 39...43, count: 200, distance: 12, direction: .towardOlder)
        #expect(older == Array(45..<57) + Array((28..<40).reversed()))
        let newer = TimelineTextPrefetch.indices(visible: 40...44, previous: nil, count: 200, distance: 12, direction: .towardNewer)
        #expect(newer == Array((28..<40).reversed()) + Array(45..<57))
    }

    @Test func fastScrollPreparesNextViewportWithoutIncreasingWork() {
        let older = TimelineTextPrefetch.indices(visible: 100...104, previous: 50...54, count: 300, distance: 12, direction: .towardOlder)
        #expect(Array(older.prefix(5)) == Array(150...154))
        #expect(older.contains(105) && older.contains(99))
        #expect(older.count <= 24)
        let newer = TimelineTextPrefetch.indices(visible: 100...104, previous: 150...154, count: 300, distance: 12, direction: .towardNewer)
        #expect(Array(newer.prefix(5)) == Array((50...54).reversed()))
        #expect(newer.contains(105) && newer.contains(99))
        #expect(newer.count <= 24)
    }

    @Test(arguments: [0...4, 40...44, 95...99]) func boundariesAndDirectionChangesStayOutsideVisibleRows(visible: ClosedRange<Int>) {
        for previous in [0...4, 50...54, 95...99] {
            let indices = TimelineTextPrefetch.indices(visible: visible, previous: previous, count: 100, distance: 12, direction: .towardOlder)
            #expect(indices.count <= 24)
            #expect(Set(indices).count == indices.count)
            #expect(indices.allSatisfy { 0 <= $0 && $0 < 100 && !visible.contains($0) })
        }
    }

    @Test func largeIndicesAndTinyListsStayInBounds() {
        let indices = TimelineTextPrefetch.indices(visible: (Int.max - 10)...(Int.max - 6), previous: 0...4, count: Int.max, distance: 12, direction: nil)
        #expect(indices.allSatisfy { 0 <= $0 && $0 < Int.max })
        #expect(indices.count <= 24)
        #expect(TimelineTextPrefetch.indices(visible: 0...0, previous: nil, count: 1, distance: 12, direction: nil).isEmpty)
        #expect(TimelineTextPrefetch.indices(visible: 0...0, previous: nil, count: 0, distance: 12, direction: nil).isEmpty)
    }

    @Test func overlappingPredictedViewportOnlyPreparesNewRows() {
        let indices = TimelineTextPrefetch.indices(visible: 100...200, previous: 50...150, count: 500, distance: 12, direction: .towardOlder)
        #expect(indices.allSatisfy { !((100...200).contains($0)) })
        #expect(indices.contains(201))
        #expect(indices.count <= 24)
    }
}
