import Foundation
import Testing
@testable import TijeraCore

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

private func state(_ ranges: [TimeRange], duration: Double = 20) -> ReviewState {
    var state = ReviewState(duration: duration)
    state.replaceDetected(ranges)
    return state
}

@Suite struct ReviewStateTests {
    @Test func detectedStartsPending() {
        let s = state([r(5, 6), r(1, 2)])
        #expect(s.pendingCount == 2)
        #expect(s.cuts.isEmpty)
        #expect(s.segments.map(\.range) == [r(1, 2), r(5, 6)])
    }

    @Test func onlyApprovedAreCut() {
        var s = state([r(1, 2), r(3, 4), r(5, 6)])
        s.decide(s.segments[0].id, .cut)
        s.decide(s.segments[1].id, .keep)
        #expect(s.cuts == [r(1, 2)])
        #expect(s.pendingCount == 1)
    }

    @Test func redetectKeepsDecisionsAndEdits() {
        var s = state([r(1, 2), r(3, 4), r(5, 6), r(8, 9)])
        s.decide(s.segments[0].id, .cut)
        s.decide(s.segments[1].id, .keep)
        s.setRange(s.segments[2].id, r(5.2, 5.8))
        let preserved = Array(s.segments.prefix(3))
        s.replaceDetected([r(12, 13)])
        #expect(Array(s.segments.prefix(3)) == preserved)
        #expect(s.segments.map(\.range).last == r(12, 13))
        #expect(s.segments.count == 4)
    }

    @Test func redetectSkipsOverlapWithDecided() {
        var s = state([r(1, 2)])
        s.decide(s.segments[0].id, .keep)
        s.replaceDetected([r(0.5, 2.5), r(4, 5)])
        #expect(s.segments.map(\.range) == [r(1, 2), r(4, 5)])
    }

    @Test func manualCutIsApprovedAndAbsorbs() {
        var s = state([r(3, 5)])
        s.addManualCut(r(2, 4))
        #expect(s.segments.count == 1)
        #expect(s.cuts == [r(2, 5)])
        #expect(s.segments[0].isManual)
    }

    @Test func manualCutTrimsKeptSegment() {
        var s = state([r(3, 5)])
        s.decide(s.segments[0].id, .keep)
        s.addManualCut(r(2, 4))
        #expect(s.cuts == [r(2, 4)])
        #expect(s.segments.last?.decision == .keep)
        #expect(s.segments.last?.range == r(4, 5))
    }

    @Test func manualCutInsideKeptSegmentSplitsIt() {
        var s = state([r(3, 9)])
        s.decide(s.segments[0].id, .keep)
        s.addManualCut(r(5, 6))
        #expect(s.segments.map(\.range) == [r(3, 5), r(5, 6), r(6, 9)])
        #expect(s.segments.map(\.decision) == [.keep, .cut, .keep])
        #expect(Set(s.segments.map(\.id)).count == 3)
    }

    @Test func manualCutIsClampedToVideo() {
        var s = ReviewState(duration: 10)
        s.addManualCut(r(-3, 2))
        s.addManualCut(r(9, 40))
        s.addManualCut(r(50, 60))
        #expect(s.cuts == [r(0, 2), r(9, 10)])
    }

    @Test func edgesStayInsideVideoAndNeighbours() {
        var s = state([r(1, 2), r(4, 5), r(8, 9)], duration: 10)
        s.setRange(s.segments[1].id, r(0, 9.5))
        #expect(s.segments[1].range == r(2, 8))
        #expect(s.segments[1].isAdjusted)
        s.setRange(s.segments[2].id, r(8.5, 30))
        #expect(s.segments[2].range == r(8.5, 10))
    }

    @Test func cutAllLeavesKeptAlone() {
        var s = state([r(1, 2), r(3, 4), r(5, 6)])
        s.decide(s.segments[1].id, .keep)
        s.cutAllPending()
        #expect(s.cuts == [r(1, 2), r(5, 6)])
        #expect(s.pendingCount == 0)
    }

    @Test func removeDeletesOnlyThatSegment() {
        var s = state([r(1, 2), r(3, 4)])
        s.remove(s.segments[0].id)
        #expect(s.segments.map(\.range) == [r(3, 4)])
    }

    @Test func undoRedoRestoresExactState() {
        let first = state([r(1, 2), r(3, 4)])
        var h = History(first)
        #expect(!h.canUndo)
        h.apply { $0.cutAllPending() }
        let second = h.current
        h.undo()
        #expect(h.current == first && h.canRedo)
        h.redo()
        #expect(h.current == second)
        h.undo()
        h.apply { $0.addManualCut(r(7, 8)) }
        #expect(!h.canRedo)
    }

    @Test func redetectingTheSameKeepsIdentity() {
        var s = state([r(1, 2), r(3, 4)])
        let before = s
        s.replaceDetected([r(1, 2), r(3, 4)])
        #expect(s == before)
    }

    @Test func amendChangesWithoutHistory() {
        var h = History(state([r(1, 2)]))
        h.amend { $0.replaceDetected([r(5, 6)]) }
        #expect(!h.canUndo)
        #expect(h.current.segments.map(\.range) == [r(5, 6)])
    }

    @Test func noOpDoesNotCreateHistory() {
        var h = History(state([r(1, 2)]))
        h.apply { $0.decide(UUID(), .cut) }
        #expect(!h.canUndo)
    }
}
