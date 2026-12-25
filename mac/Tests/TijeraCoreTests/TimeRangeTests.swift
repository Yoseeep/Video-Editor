import Testing
import TijeraCore

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

@Suite struct TimeRangeTests {
    private let limits = r(0, 20)

    @Test func edgesMoveOnTheirOwn() {
        #expect(r(5, 8).dragged(.start, by: -2, within: limits) == r(3, 8))
        #expect(r(5, 8).dragged(.end, by: 4, within: limits) == r(5, 12))
    }

    @Test func wholeRangeKeepsItsLength() {
        #expect(r(5, 8).dragged(.whole, by: 3, within: limits) == r(8, 11))
        #expect(r(5, 8).dragged(.whole, by: -9, within: limits) == r(0, 3))
        #expect(r(5, 8).dragged(.whole, by: 90, within: r(4, 10)) == r(7, 10))
    }

    @Test func edgesStayInsideAndNeverCross() {
        #expect(r(5, 8).dragged(.start, by: -90, within: r(4, 10)) == r(4, 8))
        #expect(r(5, 8).dragged(.end, by: 90, within: r(4, 10)) == r(5, 10))
        #expect(r(5, 8).dragged(.start, by: 90, within: limits) == r(7.95, 8))
        #expect(r(5, 8).dragged(.end, by: -90, within: limits) == r(5, 5.05))
    }
}
